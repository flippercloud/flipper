require "flipper/poller"
require "flipper/adapters/http"
require "open3"
require "rbconfig"
require "timeout"

RSpec.describe Flipper::Poller do
  let(:url) { "http://app.com/flipper" }
  let(:remote_adapter) { Flipper::Adapters::Http.new(url: url) }
  let(:local) { Flipper.new(subject.adapter) }

  subject do
    described_class.new(
      remote_adapter: remote_adapter,
      start_automatically: false,
      shutdown_automatically: false,
      interval: 3600 # 1 hour
    )
  end

  before do
    stub_request(:get, "#{url}/features?exclude_gate_names=true")
      .to_return(body: JSON.generate(features: []))

    allow(subject).to receive(:loop).and_yield # Make loop just call once
    allow(subject).to receive(:wait_for_stop).and_return(false) # Disable condition waits
    allow(Thread).to receive(:new).and_yield   # Disable separate thread
  end

  describe "#adapter" do
    it "always returns same memory adapter instance" do
      expect(subject.adapter).to be_a(Flipper::Adapters::Memory)
      expect(subject.adapter.object_id).to eq(subject.adapter.object_id)
    end
  end

  describe "#sync" do
    it "syncs remote adapter to local adapter" do
      stub_request(:get, "#{url}/features?exclude_gate_names=true")
        .to_return(body: JSON.generate(
          features: [
            {
              key: "polling",
              gates: [
                { key: "boolean", value: true }
              ]
            }
          ]
        ))

      expect(local.enabled?(:polling)).to be(false)
      subject.sync
      expect(local.enabled?(:polling)).to be(true)
    end

    context "when poll-shutdown header is present" do
      before do
        stub_request(:get, "#{url}/features?exclude_gate_names=true")
          .to_return(
            body: JSON.generate(
              features: [
                {
                  key: "polling",
                  gates: [
                    { key: "boolean", value: true }
                  ]
                }
              ]
            ),
            headers: { "poll-shutdown" => "true" }
          )
      end

      it "stops the poller when poll-shutdown header is true" do
        expect(subject).to receive(:stop).and_call_original
        subject.sync
      end

      it "prevents poller from restarting after shutdown" do
        subject.sync # This should trigger shutdown

        # Try to start again - should be a no-op
        expect(Thread).not_to receive(:new)
        subject.start
      end

      it "instruments the shutdown_requested event" do
        instrumenter = subject.instance_variable_get(:@instrumenter)

        expect(instrumenter).to receive(:instrument).with(
          "poller.#{Flipper::InstrumentationNamespace}",
          { operation: :poll }
        ).and_call_original

        expect(instrumenter).to receive(:instrument).with(
          "poller.#{Flipper::InstrumentationNamespace}",
          { operation: :shutdown_requested }
        ).and_call_original

        expect(instrumenter).to receive(:instrument).with(
          "poller.#{Flipper::InstrumentationNamespace}",
          { operation: :stop }
        )

        subject.sync
      end
    end

    context "when poll-shutdown header is present on error response" do
      before do
        stub_request(:get, "#{url}/features?exclude_gate_names=true")
          .to_return(
            status: 404,
            body: JSON.generate({ error: "Not found" }),
            headers: { "poll-shutdown" => "true" }
          )
      end

      it "stops polling even when sync fails with error response" do
        # sync will raise an error, but should still check shutdown header
        expect { subject.sync }.to raise_error(Flipper::Adapters::Http::Error)

        # Verify shutdown was triggered
        expect(Thread).not_to receive(:new)
        subject.start
      end
    end

    context "when poll-shutdown header is false" do
      before do
        stub_request(:get, "#{url}/features?exclude_gate_names=true")
          .to_return(
            body: JSON.generate(
              features: [
                {
                  key: "polling",
                  gates: [
                    { key: "boolean", value: true }
                  ]
                }
              ]
            ),
            headers: { "poll-shutdown" => "false" }
          )
      end

      it "does not stop the poller" do
        expect(subject).not_to receive(:stop)
        subject.sync
      end
    end

    context "when poll-shutdown header is missing" do
      before do
        stub_request(:get, "#{url}/features?exclude_gate_names=true")
          .to_return(
            body: JSON.generate(
              features: [
                {
                  key: "polling",
                  gates: [
                    { key: "boolean", value: true }
                  ]
                }
              ]
            )
          )
      end

      it "does not stop the poller" do
        expect(subject).not_to receive(:stop)
        subject.sync
      end
    end

    context "when poll-interval header is lower than initial interval" do
      before do
        stub_request(:get, "#{url}/features?exclude_gate_names=true")
          .to_return(
            body: JSON.generate(
              features: [
                {
                  key: "polling",
                  gates: [
                    { key: "boolean", value: true }
                  ]
                }
              ]
            ),
            headers: { "poll-interval" => "30" }
          )
      end

      it "uses the initial interval as minimum" do
        expect(subject.interval).to eq(3600.0)
        subject.sync
        expect(subject.interval).to eq(3600.0) # Keeps 3600 because it's the initial interval
      end
    end

    context "when poll-interval header is below minimum" do
      subject do
        described_class.new(
          remote_adapter: remote_adapter,
          start_automatically: false,
          interval: 10 # Set initial to minimum
        )
      end

      before do
        stub_request(:get, "#{url}/features?exclude_gate_names=true")
          .to_return(
            body: JSON.generate(
              features: [
                {
                  key: "polling",
                  gates: [
                    { key: "boolean", value: true }
                  ]
                }
              ]
            ),
            headers: { "poll-interval" => "5" }
          )
      end

      it "enforces minimum poll interval" do
        expect(subject.interval).to eq(10.0)
        subject.sync
        # Header says 5, minimum is 10, initial is 10, so max(5->10, 10) = 10
        expect(subject.interval).to eq(Flipper::Poller::MINIMUM_POLL_INTERVAL)
      end
    end

    context "when poll-interval header is higher than initial interval" do
      subject do
        described_class.new(
          remote_adapter: remote_adapter,
          start_automatically: false,
          interval: 20
        )
      end

      before do
        stub_request(:get, "#{url}/features?exclude_gate_names=true")
          .to_return(
            body: JSON.generate(
              features: [
                {
                  key: "polling",
                  gates: [
                    { key: "boolean", value: true }
                  ]
                }
              ]
            ),
            headers: { "poll-interval" => "60" }
          )
      end

      it "updates to the higher interval from header" do
        expect(subject.interval).to eq(20.0)
        subject.sync
        expect(subject.interval).to eq(60.0) # Uses 60 because it's higher than initial 20
      end
    end

    context "when poll-interval header can decrease back to initial interval" do
      subject do
        described_class.new(
          remote_adapter: remote_adapter,
          start_automatically: false,
          interval: 10
        )
      end

      before do
        # First sync increases interval to 60
        stub_request(:get, "#{url}/features?exclude_gate_names=true")
          .to_return(
            body: JSON.generate(
              features: [
                {
                  key: "polling",
                  gates: [
                    { key: "boolean", value: true }
                  ]
                }
              ]
            ),
            headers: { "poll-interval" => "60" }
          ).times(1).then
          .to_return(
            body: JSON.generate(
              features: [
                {
                  key: "polling",
                  gates: [
                    { key: "boolean", value: true }
                  ]
                }
              ]
            ),
            headers: { "poll-interval" => "10" }
          )
      end

      it "allows interval to go back down to initial after being increased" do
        expect(subject.interval).to eq(10.0)

        # First sync: header says 60, initial is 10, so use 60
        subject.sync
        expect(subject.interval).to eq(60.0)

        # Second sync: header says 10, initial is 10, so use 10
        subject.sync
        expect(subject.interval).to eq(10.0)
      end
    end

    context "when poll-interval header is missing" do
      before do
        stub_request(:get, "#{url}/features?exclude_gate_names=true")
          .to_return(
            body: JSON.generate(
              features: [
                {
                  key: "polling",
                  gates: [
                    { key: "boolean", value: true }
                  ]
                }
              ]
            )
          )
      end

      it "does not change the interval" do
        original_interval = subject.interval
        subject.sync
        expect(subject.interval).to eq(original_interval)
      end
    end
  end

  describe "#stop" do
    it "joins the worker thread instead of killing it" do
      thread = instance_double(Thread)
      subject.instance_variable_set(:@thread, thread)

      expect(thread).not_to receive(:kill)
      expect(thread).to receive(:join).with(Flipper::Poller::STOP_JOIN_TIMEOUT)

      subject.stop
    end

    it "does not join itself when shutdown is requested from the poller thread" do
      stub_request(:get, "#{url}/features?exclude_gate_names=true")
        .to_return(
          status: 200,
          body: JSON.generate(features: []),
          headers: { "poll-shutdown" => "true" }
        )

      subject.instance_variable_set(:@thread, Thread.current)

      expect(Thread.current).not_to receive(:kill)
      expect(Thread.current).not_to receive(:join)

      subject.run
    end

    it "does not raise when the worker died with an error" do
      allow(Thread).to receive(:new).and_call_original
      allow(subject).to receive(:loop).and_call_original
      crash = Queue.new
      allow(subject).to receive(:wait_for_stop) do
        crash.pop
        raise RangeError
      end

      subject.start
      crash << true
      Timeout.timeout(5) { sleep 0.01 while subject.thread.alive? }

      expect { subject.stop }.not_to raise_error
    end

    it "can be called by an instrumenter while the worker is starting" do
      poller = nil
      instrumenter = Class.new do
        define_method(:instrument) do |_name, payload = {}, &block|
          poller.stop if payload[:operation] == :thread_start
          block&.call(payload)
        end
      end.new
      poller = described_class.new(
        remote_adapter: remote_adapter,
        instrumenter: instrumenter,
        start_automatically: false,
        shutdown_automatically: false
      )
      allow(Thread).to receive(:new).and_call_original
      allow(poller).to receive(:wait_for_stop).and_call_original

      expect { poller.start }.not_to raise_error
      expect(poller.thread.join(5)).to be(poller.thread)
    end

    it "joins a worker that was starting when stop was called" do
      allow(Thread).to receive(:new).and_call_original
      allow(subject).to receive(:loop).and_call_original
      allow(subject).to receive(:wait_for_stop).and_call_original

      in_window = Queue.new
      release = Queue.new
      go = Queue.new
      stopping = Queue.new
      starter = Thread.new { go.pop; subject.start }
      stopper = Thread.new { go.pop; stopping << true; subject.stop }

      allow(Thread).to receive(:new).and_wrap_original do |original, *args, &block|
        if Thread.current.equal?(starter)
          in_window << true
          release.pop
        end
        original.call(*args, &block)
      end

      go << true
      Timeout.timeout(5) { in_window.pop }
      go << true
      Timeout.timeout(5) { stopping.pop }
      Timeout.timeout(5) { Thread.pass until stopper.status == "sleep" || !stopper.alive? }

      expect(stopper).to be_alive

      release << true
      expect(stopper.join(5)).to be(stopper)
      expect(subject.thread).not_to be_alive
    ensure
      release&.push(true)
      starter&.join(5)
      stopper&.join(5)
    end

    it "wakes and joins a waiting worker, then starts a replacement" do
      allow(Thread).to receive(:new).and_call_original
      allow(subject).to receive(:loop).and_call_original

      waiting = Queue.new
      allow(subject).to receive(:wait_for_stop).and_wrap_original do |original, *args|
        waiting << true
        original.call(*args)
      end

      subject.start
      Timeout.timeout(5) { waiting.pop }
      first_worker = subject.thread

      subject.stop

      expect(first_worker).not_to be_alive

      subject.start
      Timeout.timeout(5) { waiting.pop }
      second_worker = subject.thread

      expect(second_worker).not_to be(first_worker)
      expect(second_worker).to be_alive
    ensure
      subject.stop
    end
  end

  describe "#start" do
    it "starts the poller thread" do
      expect(Thread).to receive(:new).and_yield
      expect(subject).to receive(:loop).and_yield
      expect(subject).to receive(:sync)
      subject.start
    end

    it "waits out the interval after a recent sync before polling again" do
      allow(Concurrent).to receive(:monotonic_time).and_return(4000.0, 4005.0)
      subject.sync
      allow(subject).to receive(:jitter).and_return(0)

      expect(subject).to receive(:wait_for_stop).with(0).ordered.and_return(false)
      expect(subject).to receive(:wait_for_stop).with(3595.0).ordered.and_return(false)
      expect(subject).to receive(:sync).ordered
      expect(subject).to receive(:wait_for_stop).with(3600.0).ordered.and_return(false)
      subject.start
    end

    it "skips the next sync when stopped during the wait after a recent sync" do
      allow(Concurrent).to receive(:monotonic_time).and_return(4000.0, 4005.0)
      subject.sync
      allow(subject).to receive(:jitter).and_return(0)

      expect(subject).to receive(:wait_for_stop).with(0).ordered.and_return(false)
      expect(subject).to receive(:wait_for_stop).with(3595.0).ordered.and_return(true)
      expect(subject).not_to receive(:sync)
      subject.start
    end

    it "polls right away when it has never synced" do
      allow(Concurrent).to receive(:monotonic_time).and_return(4000.0)
      allow(subject).to receive(:jitter).and_return(0)

      expect(subject).to receive(:wait_for_stop).with(0).ordered.and_return(false)
      expect(subject).to receive(:sync).ordered
      expect(subject).to receive(:wait_for_stop).with(3600.0).ordered.and_return(false)
      subject.start
    end

    it "keeps using its Mutex after a fork" do
      mutex = subject.instance_variable_get(:@mutex)
      allow(Process).to receive(:pid).and_return(Process.pid + 1)

      expect(mutex).to be_instance_of(Mutex)
      expect { subject.start }.not_to raise_error
      expect(subject.instance_variable_get(:@mutex)).to equal(mutex)
    end

    it "updates its process state after a fork" do
      parent_pid = subject.instance_variable_get(:@pid)
      allow(Process).to receive(:pid).and_return(parent_pid + 1)

      subject.start
      expect(subject.instance_variable_get(:@pid)).to eq(parent_pid + 1)
    end

    it "does not expose the raw mutex" do
      expect(subject).not_to respond_to(:mutex)
    end

    context "after shutdown_requested" do
      before do
        stub_request(:get, "#{url}/features?exclude_gate_names=true")
          .to_return(
            body: JSON.generate(features: []),
            headers: { "poll-shutdown" => "true" }
          )
      end

      it "does not start when shutdown was requested" do
        subject.sync # This triggers shutdown

        expect(Thread).not_to receive(:new)
        subject.start
      end

      it "allows starting after a fork" do
        subject.sync # This triggers shutdown

        # Simulate fork by changing PID
        allow(Process).to receive(:pid).and_return(Process.pid + 1)

        # After fork, start should work again
        expect(Thread).to receive(:new).and_yield
        expect(subject).to receive(:loop).and_yield
        expect(subject).to receive(:sync)
        subject.start
      end

      it "serializes a shutdown request with fork reset" do
        allow(Thread).to receive(:new).and_call_original
        allow(Process).to receive(:pid).and_return(Process.pid + 1)
        mutex = subject.instance_variable_get(:@mutex)
        started = Queue.new
        mutex.lock

        thread = Thread.new do
          started << true
          subject.send(:request_shutdown)
        end
        started.pop

        Timeout.timeout(2) do
          Thread.pass until thread.status == "sleep"
        end
        expect(thread).to be_alive

        mutex.unlock
        thread.join(1)

        expect(subject.instance_variable_get(:@pid)).to eq(Process.pid)
        expect(subject.instance_variable_get(:@shutdown_requested)).to be(true)
      ensure
        mutex&.unlock if mutex&.owned?
        thread&.join(1)
      end

      it "starts one fresh worker in a real forked child" do
        skip "Process.fork is not supported" unless Process.respond_to?(:fork)
        allow(Thread).to receive(:new).and_call_original

        script = <<~'RUBY'
          require "flipper"

          class ForkTestPoller < Flipper::Poller
            def run
              wait_for_stop(3600)
            end

            def pause_next_start(acquired, release)
              @start_acquired = acquired
              @release_start = release
            end

            private

            def reset_if_forked
              super
              return unless start_acquired = @start_acquired

              @start_acquired = nil
              start_acquired << true
              @release_start.pop
            end
          end

          poller = ForkTestPoller.new(
            remote_adapter: Object.new,
            start_automatically: false,
            shutdown_automatically: false
          )
          poller.start
          parent_worker = poller.thread
          poller.send(:request_shutdown)
          inherited_mutex = poller.instance_variable_get(:@mutex)
          raise "poller does not use Mutex" unless inherited_mutex.instance_of?(Mutex)
          mutex_locked = Queue.new
          release_mutex = Queue.new
          mutex_holder = Thread.new do
            inherited_mutex.lock
            mutex_locked << true
            release_mutex.pop
            inherited_mutex.unlock
          end
          mutex_locked.pop

          begin
            child_pid = fork do
              success = false
              release_start = nil
              first_start = nil
              second_start = nil

              begin
                inherited_worker = poller.thread
                raise "inherited worker is unexpectedly alive" if inherited_worker.alive?

                start_acquired = Queue.new
                release_start = Queue.new
                poller.pause_next_start(start_acquired, release_start)
                first_start = Thread.new { poller.start }
                start_acquired.pop

                second_start = Thread.new { poller.start }
                raise "competing start did not return" unless second_start.join(1)

                release_start << true
                raise "first start did not return" unless first_start.join(1)

                child_worker = poller.thread
                raise "inherited mutex was replaced" unless poller.instance_variable_get(:@mutex).equal?(inherited_mutex)
                raise "worker was not replaced" if child_worker.equal?(inherited_worker)
                raise "replacement worker is not alive" unless child_worker.alive?
                success = true
              rescue => error
                warn error.message
              ensure
                release_start << true if release_start
                first_start&.join(1)
                second_start&.join(1)
                poller.stop
                poller.thread&.join(1)
              end

              exit!(success ? 0 : 1)
            end

            deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
            status = nil
            until status
              if result = Process.wait2(child_pid, Process::WNOHANG)
                _, status = result
              elsif Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
                Process.kill("KILL", child_pid)
                Process.wait(child_pid)
                raise "forked child timed out"
              else
                sleep 0.01
              end
            end
          ensure
            release_mutex << true
            mutex_holder.join(1)
            poller.stop
            parent_worker.join(1)
          end

          exit(status.success? ? 0 : 1)
        RUBY

        _, stderr, status = Open3.capture3(
          RbConfig.ruby,
          "-Ilib",
          "-e",
          script,
          chdir: File.expand_path("../..", __dir__)
        )

        expect(status).to be_success, stderr
      end
    end
  end
end
