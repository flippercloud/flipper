require 'flipper/cloud/configuration'
require 'flipper/adapters/instrumented'

RSpec.describe Flipper::Cloud::Configuration do
  let(:required_options) do
    { token: "asdf" }
  end

  it "can set token" do
    instance = described_class.new(required_options)
    expect(instance.token).to eq(required_options[:token])
  end

  it "can set token from ENV var" do
    ENV["FLIPPER_CLOUD_TOKEN"] = "from_env"
    instance = described_class.new(required_options.reject { |k, v| k == :token })
    expect(instance.token).to eq("from_env")
  end

  it "can set instrumenter" do
    instrumenter = Object.new
    instance = described_class.new(required_options.merge(instrumenter: instrumenter))
    expect(instance.instrumenter).to be_a(Flipper::Cloud::Telemetry::Instrumenter)
    expect(instance.instrumenter.instrumenter).to be(instrumenter)
  end

  it "does not start telemetry when telemetry is disabled" do
    allow(Flipper::Cloud::Telemetry).to receive(:new).and_call_original
    instrumenter = Object.new
    instance = described_class.new(required_options.merge(telemetry_enabled: false, instrumenter: instrumenter))

    expect(instance.telemetry).to be_nil
    expect(instance.instrumenter).to be(instrumenter)
    expect(Flipper::Cloud::Telemetry).not_to have_received(:new)
  end

  it "can set read_timeout" do
    instance = described_class.new(required_options.merge(read_timeout: 5))
    expect(instance.read_timeout).to eq(5)
  end

  it "can set read_timeout from ENV var" do
    ENV["FLIPPER_CLOUD_READ_TIMEOUT"] = "9"
    instance = described_class.new(required_options.reject { |k, v| k == :read_timeout })
    expect(instance.read_timeout).to eq(9)
  end

  it "can set open_timeout" do
    instance = described_class.new(required_options.merge(open_timeout: 5))
    expect(instance.open_timeout).to eq(5)
  end

  it "can set open_timeout from ENV var" do
    ENV["FLIPPER_CLOUD_OPEN_TIMEOUT"] = "9"
    instance = described_class.new(required_options.reject { |k, v| k == :open_timeout })
    expect(instance.open_timeout).to eq(9)
  end

  it "can set write_timeout" do
    instance = described_class.new(required_options.merge(write_timeout: 5))
    expect(instance.write_timeout).to eq(5)
  end

  it "can set write_timeout from ENV var" do
    ENV["FLIPPER_CLOUD_WRITE_TIMEOUT"] = "9"
    instance = described_class.new(required_options.reject { |k, v| k == :write_timeout })
    expect(instance.write_timeout).to eq(9)
  end

  it "can set sync_interval" do
    instance = described_class.new(required_options.merge(sync_interval: 15))
    expect(instance.sync_interval).to eq(15)
  end

  it "can set sync_interval from ENV var" do
    ENV["FLIPPER_CLOUD_SYNC_INTERVAL"] = "15"
    instance = described_class.new(required_options.reject { |k, v| k == :sync_interval })
    expect(instance.sync_interval).to eq(15)
  end

  describe "default sync_interval" do
    around do |example|
      saved = ENV.to_h.slice("FLIPPER_CLOUD_SYNC_INTERVAL", "FLIPPER_CLOUD_SYNC_SECRET")
      saved.each_key { |key| ENV.delete(key) }
      example.run
    ensure
      saved.each { |key, value| ENV[key] = value }
    end

    it "is 10 seconds when syncing by poll" do
      instance = described_class.new(required_options)
      expect(instance.sync_interval).to eq(10)
    end

    it "is 5 minutes when syncing by webhook" do
      instance = described_class.new(required_options.merge(sync_secret: "secret"))
      expect(instance.sync_interval).to eq(300)
    end

    it "follows sync_secret set after initialize" do
      instance = described_class.new(required_options)
      instance.sync_secret = "secret"
      expect(instance.sync_interval).to eq(300)
    end

    it "is overridden by the sync_interval option when syncing by webhook" do
      instance = described_class.new(required_options.merge(sync_secret: "secret", sync_interval: 30))
      expect(instance.sync_interval).to eq(30)
    end

    it "is overridden by the ENV var when syncing by webhook" do
      ENV["FLIPPER_CLOUD_SYNC_INTERVAL"] = "30"
      instance = described_class.new(required_options.merge(sync_secret: "secret"))
      expect(instance.sync_interval).to eq(30)
    end

    it "is passed to the poller when syncing by webhook" do
      stub_request(:get, /flippercloud\.io/).to_return(body: "{}")
      instance = described_class.new(required_options.merge(sync_secret: "secret"))
      expect(instance.send(:poller).interval).to eq(300)
    end
  end

  it "passes sync_interval into sync adapter" do
    # The initial sync of http to local invokes this web request.
    stub_request(:get, /flippercloud\.io/).to_return(body: "{}")

    instance = described_class.new(required_options.merge(sync_interval: 20))
    poller = instance.send(:poller)
    expect(poller.interval).to eq(20)
  end

  it "can set debug_output" do
    instance = described_class.new(required_options.merge(debug_output: STDOUT))
    expect(instance.debug_output).to eq(STDOUT)
  end

  it "defaults debug_output to STDOUT if FLIPPER_CLOUD_DEBUG_OUTPUT_STDOUT set to true" do
    ENV["FLIPPER_CLOUD_DEBUG_OUTPUT_STDOUT"] = "true"
    instance = described_class.new(required_options)
    expect(instance.debug_output).to eq(STDOUT)
  end

  it "defaults adapter block" do
    # The initial sync of http to local invokes this web request.
    stub_request(:get, /flippercloud\.io/).to_return(body: "{}")

    instance = described_class.new(required_options)
    expect(instance.adapter).to be_instance_of(Flipper::Adapters::DualWrite)
  end

  it "can override adapter block" do
    # The initial sync of http to local invokes this web request.
    stub_request(:get, /flippercloud\.io/).to_return(body: "{}")

    instance = described_class.new(required_options)
    instance.adapter do |adapter|
      Flipper::Adapters::Instrumented.new(adapter)
    end
    expect(instance.adapter).to be_instance_of(Flipper::Adapters::Instrumented)
  end

  it "defaults url" do
    instance = described_class.new(required_options.reject { |k, v| k == :url })
    expect(instance.url).to eq("https://www.flippercloud.io/adapter")
  end

  it "can override url using options" do
    options = required_options.merge(url: "https://localhost:5000/adapter")
    instance = described_class.new(options)
    expect(instance.url).to eq("https://localhost:5000/adapter")

    instance = described_class.new(required_options)
    instance.url = "https://localhost:5000/adapter"
    expect(instance.url).to eq("https://localhost:5000/adapter")
  end

  it "requires https url" do
    invalid_urls = [
      "http://localhost:5000/adapter",
      "https://",
      "https:localhost:5000/adapter",
      "https://local host:5000/adapter",
    ]

    invalid_urls.each do |url|
      options = required_options.merge(url: url)
      expect { described_class.new(options) }.to raise_error(ArgumentError, /must use https/)
    end

    instance = described_class.new(required_options)
    expect { instance.url = "http://localhost:5000/adapter" }.to raise_error(ArgumentError, /must use https/)
  end

  it "keeps the validated url immutable" do
    url = String.new("https://localhost:5000/adapter")
    instance = described_class.new(required_options.merge(url: url))

    url.replace("http://localhost:5000/adapter")

    expect(instance.url).to eq("https://localhost:5000/adapter")
    expect(instance.url).to be_frozen
    expect { instance.url.replace("http://localhost:5000/adapter") }.to raise_error(FrozenError)
    expect(instance.send(:http_adapter).client.uri.scheme).to eq("https")
  end

  it "can override URL using ENV var" do
    ENV["FLIPPER_CLOUD_URL"] = "https://example.com"
    instance = described_class.new(required_options.reject { |k, v| k == :url })
    expect(instance.url).to eq("https://example.com")
  end

  it "defaults sync_method to :poll" do
    instance = described_class.new(required_options)

    expect(instance.sync_method).to eq(:poll)
  end

  it "sets sync_method to :webhook if sync_secret provided" do
    # The initial sync of http to local invokes this web request.
    stub_request(:get, /flippercloud\.io/).to_return(body: "{}")

    instance = described_class.new(required_options.merge({
      sync_secret: "secret",
    }))

    expect(instance.sync_method).to eq(:webhook)
    expect(instance.adapter).to be_instance_of(Flipper::Adapters::DualWrite)
  end

  it "sets sync_method to :poll if sync_secret is empty" do
    instance = described_class.new(required_options.merge({
      sync_secret: "",
    }))

    expect(instance.sync_method).to eq(:poll)
  end

  it "does not treat a whitespace sync_secret as empty" do
    instance = described_class.new(required_options.merge(sync_secret: " "))

    expect(instance.sync_secret).to eq(" ")
    expect(instance.sync_method).to eq(:webhook)
  end

  it "sets sync_method to :webhook if FLIPPER_CLOUD_SYNC_SECRET set" do
    # The initial sync of http to local invokes this web request.
    stub_request(:get, /flippercloud\.io/).to_return(body: "{}")

    ENV["FLIPPER_CLOUD_SYNC_SECRET"] = "abc"
    instance = described_class.new(required_options)

    expect(instance.sync_method).to eq(:webhook)
    expect(instance.adapter).to be_instance_of(Flipper::Adapters::DualWrite)
  end

  it "sets sync_method to :poll if FLIPPER_CLOUD_SYNC_SECRET is empty" do
    ENV["FLIPPER_CLOUD_SYNC_SECRET"] = ""
    instance = described_class.new(required_options)

    expect(instance.sync_method).to eq(:poll)
  end

  it "can set sync_secret" do
    instance = described_class.new(required_options.merge(sync_secret: "from_config"))
      expect(instance.sync_secret).to eq("from_config")
  end

  it "can override sync_secret using ENV var" do
    ENV["FLIPPER_CLOUD_SYNC_SECRET"] = "from_env"
    instance = described_class.new(required_options.reject { |k, v| k == :sync_secret })
    expect(instance.sync_secret).to eq("from_env")
  end

  it "can sync with cloud" do
    body = JSON.generate({
      "features": [
        {
          "key": "search",
          "state": "on",
          "gates": [
            {
              "key": "boolean",
              "name": "boolean",
              "value": true
            },
            {
              "key": "groups",
              "name": "group",
              "value": []
            },
            {
              "key": "actors",
              "name": "actor",
              "value": []
            },
            {
              "key": "percentage_of_actors",
              "name": "percentage_of_actors",
              "value": 0
            },
            {
              "key": "percentage_of_time",
              "name": "percentage_of_time",
              "value": 0
            }
          ]
        },
        {
          "key": "history",
          "state": "off",
          "gates": [
            {
              "key": "boolean",
              "name": "boolean",
              "value": false
            },
            {
              "key": "groups",
              "name": "group",
              "value": []
            },
            {
              "key": "actors",
              "name": "actor",
              "value": []
            },
            {
              "key": "percentage_of_actors",
              "name": "percentage_of_actors",
              "value": 0
            },
            {
              "key": "percentage_of_time",
              "name": "percentage_of_time",
              "value": 0
            }
          ]
        }
      ]
    })
    stub = stub_request(:get, "https://www.flippercloud.io/adapter/features?exclude_gate_names=true").
      with({
        headers: {
          'flipper-cloud-token'=>'asdf',
        },
      }).to_return(body: body)
    instance = described_class.new(required_options)
    instance.sync

    # Check that remote was fetched.
    expect(stub).to have_been_requested

    # Check that local adapter really did sync.
    local_adapter = instance.local_adapter
    all = local_adapter.get_all
    expect(all.keys).to eq(["search", "history"])
    expect(all["search"][:boolean]).to eq("true")
    expect(all["history"][:boolean]).to eq(nil)
  end
end
