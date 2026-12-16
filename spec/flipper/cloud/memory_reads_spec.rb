require "active_support"
require "active_support/cache"
require "flipper/adapters/active_support_cache_store"
require "flipper/cloud"
require "flipper/adapters/operation_logger"
require "flipper/instrumenters/memory"

# A Cloud instance that serves reads from Memory, the way
# Flipper::Cloud.set_default builds one. Each "process" gets its own Memory and
# poller, and every process shares one local adapter (think one database).
RSpec.describe "Flipper::Cloud memory reads" do
  let(:database) { Flipper::Adapters::Memory.new }
  let(:remote) { Flipper::Adapters::Memory.new }
  let(:instrumenter) { Flipper::Instrumenters::Memory.new }
  let(:url) { "https://www.flippercloud.io/adapter/features?exclude_gate_names=true" }

  def version(number)
    Flipper::SyncVersion.new("scope", number)
  end

  let(:now) { [100] }

  def freeze_clock
    allow(Process).to receive(:clock_gettime).and_call_original
    allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC, any_args) { now.first }
  end

  # Sets what Cloud returns on the next poll.
  def cloud_has(number, enabled)
    remote.features.each { |key| remote.remove(Flipper::Feature.new(key, remote)) }
    Flipper.new(remote).enable(:search) if enabled
    Flipper.new(remote).add(:search)
    remote.sync_version = version(number)
  end

  # Returns the Cloud DSL, its poller and its memory. Pass another process's
  # memory and poller to start one of its threads instead.
  def start_process(sync_secret: nil, memory: Flipper::Cloud::SharedMemory.new, poller: nil)
    flipper_configuration = Flipper::Configuration.new
    flipper_configuration.adapter { Flipper::Adapters::OperationLogger.new(database) }
    yield flipper_configuration if block_given?

    configuration = Flipper::Cloud::Configuration.new(
      token: "asdf",
      sync_secret: sync_secret,
      instrumenter: instrumenter,
      telemetry_enabled: false,
      memory: memory,
      adapter_builder: flipper_configuration,
    )
    poller ||= Flipper::Poller.new(remote_adapter: remote, shutdown_automatically: false)
    allow(poller).to receive(:start)
    allow(configuration).to receive(:poller).and_return(poller)
    [Flipper::Cloud::DSL.new(configuration), poller, memory]
  end

  before do
    Flipper.new(database).add(:search)
    cloud_has(1, false)
  end

  it "reads from memory without querying the local adapter" do
    cloud, poller = start_process
    cloud_has(2, true)
    poller.sync
    expect(cloud.enabled?(:search)).to be(true)

    store = cloud.adapter.adapter.local.adapter.remote
    expect(store).to be_a(Flipper::Adapters::OperationLogger)
    store.reset
    10.times { cloud.enabled?(:search) }
    cloud.preload_all
    expect(store.operations).to be_empty
  end

  it "skips preloading in the memoizer middleware" do
    cloud, poller, memory = start_process
    cloud_has(2, true)
    poller.sync
    expect(cloud.preload?).to be(false)

    expect(memory).not_to receive(:get_all)
    app = ->(_env) { [200, {}, [cloud.enabled?(:search).to_s]] }
    _, _, body = Flipper::Middleware::Memoizer.new(app, preload: true).call("flipper" => cloud)
    expect(body).to eq(["true"])
  end

  it "syncs Cloud's flags into the local adapter and memory" do
    cloud, poller = start_process
    cloud_has(2, true)
    poller.sync

    expect(cloud.enabled?(:search)).to be(true)
    expect(database.get_all["search"][:boolean]).to eq("true")
    expect(database.sync_version).to eq(version(2))
  end

  it "writes explicit changes to Cloud, the local adapter and memory" do
    cloud, _poller = start_process
    stub_request(:post, "https://www.flippercloud.io/adapter/features").to_return(body: "{}")
    stub = stub_request(:post, "https://www.flippercloud.io/adapter/features/search/boolean").
      to_return(body: "{}")

    cloud.enable(:search)

    expect(stub).to have_been_requested
    expect(database.get_all["search"][:boolean]).to eq("true")
    expect(cloud.enabled?(:search)).to be(true)
  end

  # Flipper::Cloud's version check has to see the version every process
  # shares, not this process's memory, or a process that is behind would write
  # older flags over newer ones.
  it "never writes a stale poll over newer flags another process synced" do
    behind, behind_poller = start_process
    ahead, ahead_poller = start_process

    cloud_has(3, true)
    ahead_poller.sync
    expect(ahead.enabled?(:search)).to be(true)

    cloud_has(2, false) # an older cached response
    behind_poller.sync

    expect(behind.enabled?(:search)).to be(true)
    expect(database.get_all["search"][:boolean]).to eq("true")
    expect(database.sync_version).to eq(version(3))
    expect(instrumenter.events_by_name("synchronizer_stale.flipper").size).to eq(1)
  end

  it "skips a poll that changed nothing once one thread synced it" do
    cloud, poller, memory = start_process
    threads = [cloud] + 2.times.map { start_process(memory: memory, poller: poller).first }
    expect(database).to receive(:get_all).once.and_call_original

    cloud_has(2, true)
    poller.sync
    threads.each { |thread| expect(thread.enabled?(:search)).to be(true) }

    poller.sync # unchanged
    threads.each { |thread| expect(thread.enabled?(:search)).to be(true) }
  end

  it "checks the local adapter's version once per poll, not once per thread" do
    cloud, poller, memory = start_process
    threads = [cloud] + 2.times.map { start_process(memory: memory, poller: poller).first }
    cloud_has(2, true)
    poller.sync
    threads.each { |thread| expect(thread.enabled?(:search)).to be(true) }

    allow(database).to receive(:sync_version).and_call_original
    poller.sync # unchanged
    threads.each { |thread| expect(thread.enabled?(:search)).to be(true) }
    expect(database).to have_received(:sync_version).once
  end

  it "lets another thread check the stored version when one thread's check fails" do
    cloud, poller, memory = start_process
    other = start_process(memory: memory, poller: poller).first
    cloud_has(2, false)
    poller.sync
    expect(cloud.enabled?(:search)).to be(false)
    expect(other.enabled?(:search)).to be(false)

    database.sync_version = version(3) # another process synced newer flags
    Flipper.new(database).enable(:search)
    reads = 0
    allow(database).to receive(:sync_version).and_wrap_original do |original|
      reads += 1
      raise "database is down" if reads == 1
      original.call
    end

    poller.sync # unchanged
    expect(cloud.enabled?(:search)).to be(false) # its check failed
    expect(other.enabled?(:search)).to be(true)
  end

  it "takes newer stored flags when its own poll has not changed" do
    behind, behind_poller = start_process
    ahead, ahead_poller = start_process
    cloud_has(2, false)
    behind_poller.sync
    expect(behind.enabled?(:search)).to be(false)

    cloud_has(3, true)
    ahead_poller.sync
    expect(ahead.enabled?(:search)).to be(true)

    cloud_has(2, false) # behind's cached response has not changed
    behind_poller.sync
    expect(behind.enabled?(:search)).to be(true)
  end

  # A sync writes its version before its flags, so a process whose poll is
  # behind, such as a worker that just forked, can copy the local adapter
  # while another process is still writing it.
  it "copies newer stored flags again after catching another process's sync" do
    freeze_clock
    behind, behind_poller = start_process
    database.sync_version = version(5) # another process's sync has started
    Flipper.new(database).enable(:search)

    behind_poller.sync # its poll still has version 1
    expect(behind.enabled?(:search)).to be(true)
    expect(behind.enabled?(:analytics)).to be(false)

    Flipper.new(database).enable(:analytics) # and finished
    now[0] = 101
    expect(behind.enabled?(:analytics)).to be(true)
  end

  context "when the local adapter is down" do
    it "serves new flags from memory and writes them once it is back" do
      cloud, poller = start_process
      allow(database).to receive(:enable).and_raise("database down")
      allow(database).to receive(:get_all).and_raise("database down")
      cloud_has(2, true)
      poller.sync

      expect(cloud.enabled?(:search)).to be(true)
      expect(instrumenter.events_by_name("synchronizer_exception.flipper").size).to eq(1)

      allow(database).to receive(:enable).and_call_original
      allow(database).to receive(:get_all).and_call_original
      poller.sync
      expect(cloud.enabled?(:search)).to be(true)
      expect(database.get_all["search"][:boolean]).to eq("true")
    end

    it "recovers a sync that failed partway" do
      Flipper.new(database).add(:analytics)
      cloud, poller, memory = start_process
      cloud_has(2, true)
      Flipper.new(remote).enable(:analytics)
      allow(database).to receive(:enable).and_wrap_original do |original, feature, *args|
        raise "database down" if feature.key == "search"
        original.call(feature, *args)
      end
      poller.sync

      expect(cloud.enabled?(:search)).to be(true)
      expect(cloud.enabled?(:analytics)).to be(true)
      expect(database.get_all["search"][:boolean]).to be_nil

      allow(database).to receive(:enable).and_call_original
      poller.sync
      cloud.enabled?(:search)
      expect(database.get_all).to eq(memory.get_all)
    end

    it "fills memory from Cloud when it is down at boot" do
      allow(database).to receive(:get_all).and_raise("database down")
      allow(database).to receive(:features).and_raise("database down")
      cloud_has(2, true)

      cloud, _poller = start_process
      expect(cloud.enabled?(:search)).to be(true)
    end
  end

  it "fills memory once from the local adapter" do
    Flipper.new(database).enable(:search)
    cloud, _poller = start_process

    expect(cloud.enabled?(:search)).to be(true)
  end

  it "keeps adapters added with use around memory" do
    cloud, poller = start_process do |config|
      config.use Flipper::Adapters::Strict, :raise
    end
    poller.sync

    expect(cloud.enabled?(:search)).to be(false)
    expect { cloud.enabled?(:typo) }.to raise_error(Flipper::Adapters::Strict::NotFound)
  end

  # Regression: syncs skipped use wrappers, so a cache wrapper served stale flags.
  # Found by /qa on 2026-11-08
  it "sends syncs through adapters added with use" do
    cache = ActiveSupport::Cache::MemoryStore.new
    cloud, poller = start_process do |config|
      config.use Flipper::Adapters::ActiveSupportCacheStore, cache, 60
    end
    poller.sync
    expect(cloud.enabled?(:search)).to be(false)

    cloud_has(2, true)
    poller.sync
    expect(cloud.enabled?(:search)).to be(true)
  end

  it "takes newer stored flags from storage, not a cache in front of it" do
    cache = ActiveSupport::Cache::MemoryStore.new
    behind, behind_poller = start_process do |config|
      config.use Flipper::Adapters::ActiveSupportCacheStore, cache, 60
    end
    ahead, ahead_poller = start_process
    behind_poller.sync
    behind.adapter.adapter.local.adapter.get_all # fill the cache

    cloud_has(3, true)
    ahead_poller.sync
    expect(ahead.enabled?(:search)).to be(true)

    cloud_has(2, false) # an older cached response
    behind_poller.sync
    expect(behind.enabled?(:search)).to be(true)
  end

  context "webhook mode" do
    def stub_cloud(number, enabled)
      body = JSON.generate(features: [{ key: "search", gates: [{ key: "boolean", value: enabled }] }])
      stub_request(:get, %r{\Ahttps://www\.flippercloud\.io/adapter/features\?_cb=\d+&exclude_gate_names=true\z}).
        to_return(body: body, headers: { "flipper-sync-version" => number.to_s })
    end

    # Polls Cloud's flags at number. Polls and webhook syncs both read Cloud's
    # version over HTTP, so they share its scope.
    def poll_cloud(cloud, poller, number, enabled)
      scope = cloud.cloud_configuration.send(:http_adapter).instance_variable_get(:@sync_version_scope)
      cloud_has(number, enabled)
      remote.sync_version = Flipper::SyncVersion.new(scope, number)
      poller.sync
    end

    it "syncs the local adapter and memory with one request" do
      cloud, _poller = start_process(sync_secret: "secret")
      stub = stub_cloud(5, true)

      expect(cloud.sync(cache_bust: true)).to be_nil

      expect(stub).to have_been_requested.once
      expect(cloud.enabled?(:search)).to be(true)
      expect(database.get_all["search"][:boolean]).to eq("true")
      expect(database.sync_version.number).to eq(5)
    end

    it "updates memory and raises when the local adapter is down" do
      cloud, _poller = start_process(sync_secret: "secret")
      stub_cloud(5, true)
      allow(database).to receive(:enable).and_raise("database down")

      expect { cloud.sync(cache_bust: true) }.to raise_error("database down")
      expect(cloud.enabled?(:search)).to be(true)
    end

    it "syncs again on the next poll after a sync it was told to do fails partway" do
      cloud, poller = start_process(sync_secret: "secret")
      poll_cloud(cloud, poller, 5, true)
      expect(cloud.enabled?(:search)).to be(true)
      expect(database.get_all["search"][:boolean]).to eq("true")

      Flipper.new(database).disable(:search) # cleared, then the restore fails
      stub_cloud(5, true)
      allow(database).to receive(:enable).and_raise("database down")
      expect { cloud.sync(cache_bust: true) }.to raise_error("database down")
      allow(database).to receive(:enable).and_call_original

      poller.sync # unchanged
      cloud.enabled?(:search)
      expect(database.get_all["search"][:boolean]).to eq("true")
    end

    it "reloads memory from the local adapter so other processes see a webhook" do
      freeze_clock
      receiver, _poller = start_process(sync_secret: "secret")
      other, _other_poller = start_process(sync_secret: "secret")
      expect(other.enabled?(:search)).to be(false)

      stub_cloud(5, true)
      receiver.sync(cache_bust: true)
      expect(receiver.enabled?(:search)).to be(true)
      expect(other.enabled?(:search)).to be(false)

      now[0] = 110
      expect(other.enabled?(:search)).to be(true)
    end

    # A sync writes its version before its flags, so a reload can copy the
    # local adapter while another process is still writing it.
    it "copies the local adapter again after a reload during another process's sync" do
      freeze_clock
      other, _poller = start_process(sync_secret: "secret")
      expect(other.enabled?(:search)).to be(false)

      database.sync_version = version(5) # another process's sync has started
      Flipper.new(database).enable(:search)
      now[0] = 110
      expect(other.enabled?(:search)).to be(true)
      expect(other.enabled?(:analytics)).to be(false)

      Flipper.new(database).enable(:analytics) # and finished
      now[0] = 120
      expect(other.enabled?(:analytics)).to be(true)
    end

    it "copies the local adapter again after a poll found it ahead mid-sync" do
      freeze_clock
      other, poller = start_process(sync_secret: "secret")
      database.sync_version = version(5) # another process's sync has started
      Flipper.new(database).enable(:search)

      poller.sync # this process's backstop poll still has version 1
      expect(other.enabled?(:search)).to be(true)
      expect(other.enabled?(:analytics)).to be(false)

      Flipper.new(database).enable(:analytics) # and finished
      now[0] = 110
      expect(other.enabled?(:analytics)).to be(true)
    end

    # A third-party local adapter that can't store the sync version.
    let(:versionless_class) do
      Class.new do
        include Flipper::Adapter

        def initialize(adapter)
          @adapter = adapter
        end

        %i[features get get_multi add remove clear enable disable].each do |name|
          define_method(name) { |*args| @adapter.public_send(name, *args) }
        end

        def get_all(**kwargs)
          @adapter.get_all(**kwargs)
        end

        def sync_version; end

        def sync_version=(_version); end
      end
    end

    # The backstop poll's snapshot is older than a webhook's sync. A thread
    # that hasn't read since that poll must not sync the snapshot over it.
    def poll_then_webhook(cloud, poller)
      poll_cloud(cloud, poller, 1, false)
      expect(cloud.enabled?(:search)).to be(false)

      stub_cloud(2, true)
      cloud.sync(cache_bust: true)
      expect(cloud.enabled?(:search)).to be(true)
    end

    it "keeps a webhook's flags when another thread reads after an older poll" do
      local = versionless_class.new(database)
      cloud, poller, memory = start_process(sync_secret: "secret") { |config| config.adapter { local } }
      poll_then_webhook(cloud, poller)

      thread, = start_process(sync_secret: "secret", memory: memory, poller: poller) { |config| config.adapter { local } }
      expect(thread.enabled?(:search)).to be(true)
      expect(database.get_all["search"][:boolean]).to eq("true")
    end

    it "keeps a webhook's flags when another instance reads after an older poll without memory reads" do
      local = versionless_class.new(database)
      cloud, poller = start_process(sync_secret: "secret", memory: nil) { |config| config.adapter { local } }
      poll_then_webhook(cloud, poller)

      instance, = start_process(sync_secret: "secret", memory: nil, poller: poller) { |config| config.adapter { local } }
      expect(instance.enabled?(:search)).to be(true)
      expect(database.get_all["search"][:boolean]).to eq("true")
    end

    it "syncs a poll's flags and version together while a webhook imports into the poller" do
      cloud, poller, memory = start_process(sync_secret: "secret")
      thread, = start_process(sync_secret: "secret", memory: memory, poller: poller)
      poll_cloud(cloud, poller, 1, false)

      # The first thread to read syncs the poll. Land the webhook between its
      # read of the poller's flags and its read of their version.
      stub_cloud(2, true)
      webhooked = false
      allow(poller.adapter).to receive(:get_all).and_wrap_original do |original, **kwargs|
        original.call(**kwargs).tap do
          next if webhooked
          webhooked = true
          cloud.sync(cache_bust: true)
        end
      end
      thread.enabled?(:search)
      # Reading a snapshot never reads the poller's flags apart from their
      # version, so the webhook only lands mid-read without the fix.
      cloud.sync(cache_bust: true) unless webhooked

      expect(thread.enabled?(:search)).to be(true)
      expect(database.get_all["search"][:boolean]).to eq("true")
    end

    # A webhook's fetch can finish after the backstop poll already saw a
    # newer version.
    def newer_poll_then_older_webhook(cloud, poller)
      poll_cloud(cloud, poller, 6, true)
      expect(cloud.enabled?(:search)).to be(true)

      stub_cloud(5, false)
      cloud.sync(cache_bust: true)
    end

    it "keeps a newer poll's flags when an older webhook fetch finishes last" do
      cloud, poller, memory = start_process(sync_secret: "secret")
      newer_poll_then_older_webhook(cloud, poller)

      thread, = start_process(sync_secret: "secret", memory: memory, poller: poller)
      expect(thread.enabled?(:search)).to be(true)
      expect(database.get_all["search"][:boolean]).to eq("true")
    end

    it "keeps a newer poll's flags when an older webhook fetch finishes last without memory reads" do
      cloud, poller = start_process(sync_secret: "secret", memory: nil)
      newer_poll_then_older_webhook(cloud, poller)

      instance, = start_process(sync_secret: "secret", memory: nil, poller: poller)
      expect(instance.enabled?(:search)).to be(true)
      expect(database.get_all["search"][:boolean]).to eq("true")
    end

    it "keeps flags when reloading from a Memory local adapter" do
      freeze_clock
      cloud, poller = start_process(sync_secret: "secret") do |config|
        config.adapter { Flipper::Adapters::Memory.new }
      end
      cloud_has(2, true)
      poller.sync
      expect(cloud.enabled?(:search)).to be(true)

      now[0] = 110
      expect(cloud.enabled?(:search)).to be(true)
    end
  end
end
