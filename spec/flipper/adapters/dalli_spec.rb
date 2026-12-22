require 'flipper/adapters/operation_logger'
require 'flipper/adapters/dalli'
require 'logger'

RSpec.describe Flipper::Adapters::Dalli do
  let(:memory_adapter) do
    Flipper::Adapters::OperationLogger.new(Flipper::Adapters::Memory.new)
  end
  let(:cache)   { Dalli::Client.new(ENV['MEMCACHED_URL'], protocol: :meta) }
  let(:adapter) { described_class.new(memory_adapter, cache, 10) }
  let(:flipper) { Flipper.new(adapter) }

  subject { adapter }

  before do
    Dalli.logger = Logger.new('/dev/null')
    skip_on_error(Dalli::NetworkError, 'Memcached not available') do
      cache.flush
    end
  end

  it_should_behave_like 'a flipper adapter'
  it_should_behave_like 'an adapter that stores its sync version'

  it "knows ttl" do
    expect(adapter.ttl).to eq(10)
  end

  it "expires entries after an hour by default" do
    adapter = described_class.new(memory_adapter, cache)
    expect(adapter.ttl).to eq(3600)
    expect(cache).to receive(:fetch).with(anything, 3600).and_call_original
    adapter.get(flipper[:stats])
  end

  it "knows features_cache_key" do
    expect(adapter.features_cache_key).to eq("flipper/v1/features")
  end

  it "can expire features cache" do
    # cache the features
    adapter.features
    expect(cache.get("flipper/v1/features")).not_to be(nil)

    # expire cache
    adapter.expire_features_cache
    expect(cache.get("flipper/v1/features")).to be(nil)
  end

  it "can expire feature cache" do
    # cache the features
    adapter.get(flipper[:stats])
    expect(cache.get("flipper/v1/feature/stats")).not_to be(nil)

    # expire cache
    adapter.expire_feature_cache("stats")
    expect(cache.get("flipper/v1/feature/stats")).to be(nil)
  end

  it "can generate feature cache key" do
    expect(adapter.feature_cache_key("stats")).to eq("flipper/v1/feature/stats")
  end

  context "when using a prefix" do
    let(:adapter) { described_class.new(memory_adapter, cache, 0, prefix: "foo/") }
    it_should_behave_like 'a flipper adapter'

    it "knows features_cache_key" do
      expect(adapter.features_cache_key).to eq("foo/flipper/v1/features")
    end

    it "can generate feature cache key" do
      expect(adapter.feature_cache_key("stats")).to eq("foo/flipper/v1/feature/stats")
    end

    it "uses the prefix for all keys" do
      # check individual feature get cached with prefix
      adapter.get(flipper[:stats])
      expect(cache.get("foo/flipper/v1/feature/stats")).not_to be(nil)

      # check individual feature expired with prefix
      adapter.remove(flipper[:stats])
      expect(cache.get("foo/flipper/v1/feature/stats")).to be(nil)

      # enable some stuff
      flipper.enable_percentage_of_actors(:search, 10)
      flipper.enable(:stats)

      # populate the cache
      adapter.features
      adapter.get_multi([flipper[:stats], flipper[:search]])

      # verify cached with prefix
      expect(cache.get("foo/flipper/v1/features")).to eq(Set["stats", "search"])
      expect(cache.get("foo/flipper/v1/feature/search")[:percentage_of_actors]).to eq("10")
      expect(cache.get("foo/flipper/v1/feature/stats")[:boolean]).to eq("true")
    end
  end

  describe '#remove' do
    it 'expires feature' do
      feature = flipper[:stats]
      adapter.get(feature)
      adapter.remove(feature)
      expect(cache.get("flipper/v1/#{feature.key}")).to be(nil)
    end
  end

  describe '#get_multi' do
    it 'warms uncached features' do
      stats = flipper[:stats]
      search = flipper[:search]
      other = flipper[:other]
      stats.enable
      search.enable

      memory_adapter.reset

      adapter.get(stats)
      expect(cache.get("flipper/v1/feature/#{search.key}")).to be(nil)
      expect(cache.get("flipper/v1/feature/#{other.key}")).to be(nil)

      adapter.get_multi([stats, search, other])

      expect(cache.get("flipper/v1/feature/#{search.key}")[:boolean]).to eq('true')
      expect(cache.get("flipper/v1/feature/#{other.key}")[:boolean]).to be(nil)

      adapter.get_multi([stats, search, other])
      adapter.get_multi([stats, search, other])
      expect(memory_adapter.count(:get_multi)).to eq(1)
    end
  end

  describe '#get_all' do
    let(:stats) { flipper[:stats] }
    let(:search) { flipper[:search] }

    before do
      stats.enable
      search.add
    end

    it 'warms all features' do
      adapter.get_all
      get_all_cache_value = cache.get("flipper/v1/get_all")
      expect(get_all_cache_value["stats"][:boolean]).to eq("true")
      expect(get_all_cache_value["search"][:boolean]).to be(nil)
      expect(cache.get("flipper/v1/features")).to eq(Set["stats", "search"])
    end

    it 'returns same result when already cached' do
      expect(adapter.get_all).to eq(adapter.get_all)
    end

    it 'only invokes one call to wrapped adapter (for features set and gate data for each feature in set)' do
      memory_adapter.reset
      5.times { adapter.get_all }
      expect(memory_adapter.count(:get_all)).to eq(1)
      expect(memory_adapter.count).to eq(1)
    end
  end

  context "when a value is over memcached's max size" do
    let(:cache) do
      Dalli::Client.new(ENV['MEMCACHED_URL'], protocol: :meta, value_max_bytes: 2_000, compress: false)
    end
    let(:stats) { flipper[:stats] }

    before do
      300.times { |i| stats.enable_actor(Flipper::Actor.new("User;#{i}")) }
      memory_adapter.reset
    end

    it 'reads the feature from the wrapped adapter without caching it' do
      expect(adapter.get(stats)[:actors].size).to eq(300)
      expect(cache.get(adapter.feature_cache_key(stats.key))).to be(nil)
      expect(memory_adapter.count(:get)).to eq(1)
    end

    it 'reads many features from the wrapped adapter without caching them' do
      expect(adapter.get_multi([stats])[stats.key][:actors].size).to eq(300)
      expect(cache.get(adapter.feature_cache_key(stats.key))).to be(nil)
    end

    it 'reads all features from the wrapped adapter and still caches the feature names' do
      expect(adapter.get_all[stats.key][:actors].size).to eq(300)
      expect(cache.get(adapter.get_all_cache_key)).to be(nil)
      expect(cache.get(adapter.features_cache_key)).to eq(Set[stats.key])
      expect(memory_adapter.count(:get_all)).to eq(1)
    end

    it 'raises size errors from the wrapped adapter' do
      allow(memory_adapter).to receive(:get).and_raise(Dalli::ValueOverMaxSize)
      expect { adapter.get(stats) }.to raise_error(Dalli::ValueOverMaxSize)
    end
  end

  describe '#name' do
    it 'is dalli' do
      expect(subject.name).to be(:dalli)
    end
  end
end
