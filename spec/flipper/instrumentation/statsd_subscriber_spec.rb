require 'statsd'
require 'open3'
require 'flipper/adapters/instrumented'
require 'flipper/instrumentation/statsd'

RSpec.describe Flipper::Instrumentation::StatsdSubscriber do
  let(:statsd_client) { Statsd.new }
  let(:socket) { FakeUDPSocket.new }
  let(:adapter) do
    memory = Flipper::Adapters::Memory.new
    Flipper::Adapters::Instrumented.new(memory, instrumenter: ActiveSupport::Notifications)
  end
  let(:flipper) do
    Flipper.new(adapter, instrumenter: ActiveSupport::Notifications)
  end

  let(:user) { Flipper::Actor.new('1') }

  before do
    described_class.client = statsd_client
    Thread.current[:statsd_socket] = socket
  end

  after do
    described_class.client = nil
    Thread.current[:statsd_socket] = nil
  end

  after(:all) do
    ActiveSupport::Notifications.unsubscribe("flipper")
  end

  def assert_timer(metric)
    regex = /#{Regexp.escape metric}\:\d+\|ms/
    result = socket.buffer.detect { |op| op.first =~ regex }
    expect(result).not_to be_nil
  end

  def assert_counter(metric)
    result = socket.buffer.detect { |op| op.first == "#{metric}:1|c" }
    expect(result).not_to be_nil
  end

  context 'for enabled feature' do
    it 'updates feature metrics when calls happen' do
      flipper[:stats].enable(user)
      assert_timer 'flipper.feature_operation.enable'

      flipper[:stats].enabled?(user)
      assert_timer 'flipper.feature_operation.enabled'
      assert_counter 'flipper.feature.stats.enabled'
    end
  end

  context 'for disabled feature' do
    it 'updates feature metrics when calls happen' do
      flipper[:stats].disable(user)
      assert_timer 'flipper.feature_operation.disable'

      flipper[:stats].enabled?(user)
      assert_timer 'flipper.feature_operation.enabled'
      assert_counter 'flipper.feature.stats.disabled'
    end
  end

  context 'for a named instance' do
    it 'namespaces feature counters by instance' do
      Flipper.configure do |config|
        config.named(:cross_app) do |named|
          named.instrumenter = ActiveSupport::Notifications
        end
      end

      Flipper.cross_app.enable(:stats)
      Flipper.cross_app.enabled?(:stats)

      assert_timer 'flipper.feature_operation.enabled'
      assert_counter 'flipper.cross_app.feature.stats.enabled'
    end
  end

  it 'updates adapter metrics when calls happen' do
    flipper[:stats].enable(user)
    assert_timer 'flipper.adapter.memory.enable'

    flipper[:stats].enabled?(user)
    assert_timer 'flipper.adapter.memory.get'

    flipper[:stats].disable(user)
    assert_timer 'flipper.adapter.memory.disable'
  end

  # Events the gem instruments that have no metrics of their own.
  %w(synchronizer_call synchronizer_exception synchronizer_stale poller telemetry_error telemetry_retry).each do |operation|
    it "ignores #{operation} events without printing" do
      expect {
        ActiveSupport::Notifications.instrument("#{operation}.flipper", {})
      }.not_to output.to_stdout
      expect(socket.buffer).to be_empty
    end
  end

  context 'when client is nil' do
    before do
      described_class.client = nil
    end

    it 'does not raise error' do
      expect { flipper[:stats].enable(user) }.not_to raise_error
    end

    it 'does not update metrics' do
      flipper[:stats].enable(user)
      expect(socket.buffer).to be_empty
    end
  end

  it "loads the Active Support it needs itself, as apps outside Rails need" do
    # A child process so nothing else has loaded it. RUBYLIB finds the bundled gems
    # (CI installs them outside GEM_HOME) without loading Bundler.
    env = { "RUBYLIB" => $LOAD_PATH.join(File::PATH_SEPARATOR) }
    script = "require 'flipper/instrumentation/statsd'; require 'flipper'; " \
             "Flipper.new(Flipper::Adapters::Memory.new, instrumenter: ActiveSupport::Notifications).enabled?(:search)"
    _, stderr, status = Bundler.with_unbundled_env do
      Open3.capture3(env, RbConfig.ruby, "-Ilib", "-e", script, chdir: FlipperRoot.to_s)
    end

    expect(status).to be_success, stderr
  end
end
