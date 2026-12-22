require 'timeout'
require 'flipper/adapters/operation_logger'

RSpec.describe Flipper::Adapters::OperationLogger do
  let(:operations) { [] }
  let(:adapter)    { Flipper::Adapters::Memory.new }
  let(:flipper)    { Flipper.new(adapter) }

  subject { described_class.new(adapter, operations) }

  it_should_behave_like 'a flipper adapter'
  it_should_behave_like 'an adapter that stores its sync version'

  it 'shows itself when inspect' do
    subject.features
    output = subject.inspect
    expect(output).to match(/OperationLogger/)
    expect(output).to match(/operation_logger/)
    expect(output).to match(/@type=:features/)
    expect(output).to match(/@adapter=#<Flipper::Adapters::Memory/)
  end

  it 'inspects logged features without reading them through the adapter' do
    feature = Flipper::Feature.new(:stats, subject)
    subject.get(feature)
    subject.get_multi([feature])

    output = Timeout.timeout(5) { subject.inspect }

    expect(subject.count).to be(2)
    expect(output).to include('@type=:get, @args=[#<Flipper::Feature name=:stats>]')
    expect(output).to include('@type=:get_multi, @args=[[#<Flipper::Feature name=:stats>]]')
  end

  it 'inspects an operation without logging more operations' do
    subject.get(Flipper::Feature.new(:stats, subject))

    subject.operations.first.inspect

    expect(subject.count).to be(1)
  end

  describe '#get' do
    before do
      @feature = flipper[:stats]
      @result = subject.get(@feature)
    end

    it 'logs operation' do
      expect(subject.count(:get)).to be(1)
    end

    it 'returns result' do
      expect(@result).to eq(adapter.get(@feature))
    end
  end

  describe '#enable' do
    before do
      @feature = flipper[:stats]
      @gate = @feature.gate(:boolean)
      @thing = Flipper::Types::Boolean.new
      @result = subject.enable(@feature, @gate, @thing)
    end

    it 'logs operation' do
      expect(subject.count(:enable)).to be(1)
    end

    it 'returns result' do
      expect(@result).to eq(adapter.enable(@feature, @gate, @thing))
    end
  end

  describe '#disable' do
    before do
      @feature = flipper[:stats]
      @gate = @feature.gate(:boolean)
      @thing = Flipper::Types::Boolean.new
      @result = subject.disable(@feature, @gate, @thing)
    end

    it 'logs operation' do
      expect(subject.count(:disable)).to be(1)
    end

    it 'returns result' do
      expect(@result).to eq(adapter.disable(@feature, @gate, @thing))
    end
  end

  describe '#features' do
    before do
      flipper[:stats].enable
      @result = subject.features
    end

    it 'logs operation' do
      expect(subject.count(:features)).to be(1)
    end

    it 'returns result' do
      expect(@result).to eq(adapter.features)
    end
  end

  describe '#add' do
    before do
      @feature = flipper[:stats]
      @result = subject.add(@feature)
    end

    it 'logs operation' do
      expect(subject.count(:add)).to be(1)
    end

    it 'returns result' do
      expect(@result).to eq(adapter.add(@feature))
    end
  end

  describe '#import' do
    before do
      @source = Flipper::Adapters::Memory.new
      @result = subject.import(@source)
    end

    it 'logs operation' do
      expect(subject.count(:import)).to be(1)
    end

    it 'returns result' do
      expect(@result).to eq(adapter.import(@source))
    end
  end

  describe '#export' do
    before do
      @result = subject.export(format: :json, version: 1)
    end

    it 'logs operation' do
      expect(subject.count(:export)).to be(1)
    end

    it 'returns result' do
      expect(@result).to eq(adapter.export(format: :json, version: 1))
    end
  end
end
