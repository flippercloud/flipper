require 'logger'
require 'concurrent/utility/monotonic_time'
require 'concurrent/map'
require 'concurrent/atomic/atomic_fixnum'
require 'concurrent/atomic/event'

module Flipper
  class Poller
    attr_reader :adapter, :thread, :interval, :last_synced_at

    def self.instances
      @instances ||= Concurrent::Map.new
    end
    private_class_method :instances

    def self.get(key, options = {})
      instances.compute_if_absent(key) { new(options) }
    end

    def self.reset
      instances.each { |_, instance| instance.stop }.clear
    end

    MINIMUM_POLL_INTERVAL = 10
    STOP_JOIN_TIMEOUT = 1

    def initialize(options = {})
      @thread = nil
      @pid = Process.pid
      @mutex = Mutex.new
      @instrumenter = options.fetch(:instrumenter, Instrumenters::Noop)
      @remote_adapter = options.fetch(:remote_adapter)
      @last_synced_at = Concurrent::AtomicFixnum.new(0)
      @synced_at = 0
      @adapter = Adapters::Memory.new(nil, threadsafe: true)
      @shutdown_requested = false
      @stop_event = Concurrent::Event.new

      self.interval = options.fetch(:interval, 10)
      @initial_interval = @interval

      @start_automatically = options.fetch(:start_automatically, true)

      if options.fetch(:shutdown_automatically, true)
        at_exit { stop }
      end
    end

    def start
      # Fast path: Poll calls this on every adapter read.
      return if @thread && @thread.alive?
      ensure_worker_running
    end

    # Internal: The monotonic time of the last successful sync, or 0. Same as
    # last_synced_at.value but readable without a lock, since Poll checks it
    # on every adapter read.
    def synced_at
      @synced_at
    end

    def stop
      @instrumenter.instrument("poller.#{InstrumentationNamespace}", {
        operation: :stop,
      })

      thread = @mutex.synchronize do
        @stop_event.set
        @thread
      end

      # Shutdown can be requested by a sync on the poller thread itself, which
      # can't join itself. It exits once that sync returns.
      return if thread.nil? || thread.equal?(Thread.current)

      begin
        thread.join(STOP_JOIN_TIMEOUT)
      rescue Exception => error
        # join re-raises whatever the worker died with, even ones the loop
        # can't rescue, like WebMock's NetConnectNotAllowedError. Raised from
        # at_exit, that exits the process with status 1. Anything else, like
        # Ctrl-C during the join, goes through.
        raise unless error.equal?(thread.thread_variable_get(:flipper_poller_error))
      end
    end

    def run
      loop do
        break if wait_for_stop(jitter)

        # Poll syncs on boot when the local adapter is empty. Wait out the
        # rest of the interval so that sync and this one stay an interval apart.
        remaining = interval - (Concurrent.monotonic_time - @synced_at)
        break if remaining > 0 && wait_for_stop(remaining)

        begin
          sync
        rescue
          # you can instrument these using poller.flipper
        end

        break if wait_for_stop(interval)
      end
    end

    def sync
      @instrumenter.instrument("poller.#{InstrumentationNamespace}", operation: :poll) do
        begin
          @adapter.import @remote_adapter, keep_newer: true
          now = Concurrent.monotonic_time
          @last_synced_at.update { now }
          @synced_at = now
        ensure
          apply_response_headers
        end
      end
    end

    # Internal: Sets the interval in seconds for how often to poll.
    def interval=(value)
      requested_interval = Flipper::Typecast.to_float(value)
      new_interval = [requested_interval, MINIMUM_POLL_INTERVAL].max

      if requested_interval < MINIMUM_POLL_INTERVAL
        warn "Flipper::Cloud poll interval must be greater than or equal to #{MINIMUM_POLL_INTERVAL} but was #{requested_interval}. Setting interval to #{MINIMUM_POLL_INTERVAL}."
      end

      @interval = new_interval
    end

    private

    # Spreads out polls from processes that started together. Grows with the
    # interval, capped at 30 seconds.
    def jitter
      rand * [interval * 0.1, 30].min
    end

    def ensure_worker_running
      # Return early if thread is alive and avoid the mutex lock and unlock.
      return if thread_alive?

      # If another thread is starting worker thread, then return early so this
      # thread can enqueue and move on with life.
      return unless @mutex.try_lock

      begin
        reset_if_forked
        return if @shutdown_requested
        return if thread_alive?
        @stop_event = Concurrent::Event.new
        @thread = Thread.new do
          run
        rescue Exception => error
          Thread.current.thread_variable_set(:flipper_poller_error, error)
          raise
        end
        @thread&.report_on_exception = false
      ensure
        @mutex.unlock
      end

      @instrumenter.instrument("poller.#{InstrumentationNamespace}", {
        operation: :thread_start,
      })
    end

    def thread_alive?
      @thread && @thread.alive?
    end

    def wait_for_stop(timeout)
      @stop_event.wait(timeout)
    end

    def reset_if_forked
      return if @pid == Process.pid

      @pid = Process.pid
      @shutdown_requested = false
    end

    def request_shutdown
      @mutex.synchronize do
        reset_if_forked
        @shutdown_requested = true
      end
    end

    def apply_response_headers
      return unless @remote_adapter.respond_to?(:last_get_all_response)

      if response = @remote_adapter.last_get_all_response
        # shutdown based on response header
        if Flipper::Typecast.to_boolean(response["poll-shutdown"])
          request_shutdown
          @instrumenter.instrument("poller.#{InstrumentationNamespace}", {
            operation: :shutdown_requested,
          })
          stop
        end

        # update interval based on response header
        if interval = response["poll-interval"]
          self.interval = [Flipper::Typecast.to_float(interval), @initial_interval].max
        end
      end
    end
  end
end
