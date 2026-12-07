require 'sequel'
require 'open3'
require 'rbconfig'

Sequel::Model.db = Sequel.sqlite(':memory:')
Sequel.extension :migration, :core_extensions

require 'flipper/adapters/sequel'
require 'generators/flipper/templates/sequel_migration'

RSpec.describe Flipper::Adapters::Sequel do
  subject do
    described_class.new(feature_class: feature_class,
                        gate_class: gate_class)
  end

  let(:feature_class) { Flipper::Adapters::Sequel::Feature }
  let(:gate_class) { Flipper::Adapters::Sequel::Gate }

  before(:each) do
    CreateFlipperTablesSequel.new(Sequel::Model.db).up
    feature_class.dataset = feature_class.dataset
    gate_class.dataset = gate_class.dataset
  end

  after(:each) do
    CreateFlipperTablesSequel.new(Sequel::Model.db).down
  end

  it_should_behave_like 'a flipper adapter'
  it_should_behave_like 'an adapter that stores its sync version'
  it_should_behave_like 'an adapter that protects its sync version key'

  it 'warns when initialized before migrating a new database' do
    _, stderr, status = Open3.capture3(RbConfig.ruby, '-I', FlipperRoot.join('lib').to_s, '-e', <<~RUBY)
      require 'sequel'
      Sequel::Model.db = Sequel.sqlite(':memory:')
      require 'flipper-sequel'

      Flipper.instance
    RUBY

    expect(status).to be_success, stderr
    expect(stderr).to include('Run the Flipper Sequel migrations.')
  end

  it 'does not warn once the value column supports text' do
    expect { subject }.not_to output.to_stderr
  end

  it 'keeps the text upgrade warning for a legacy varchar value column' do
    Sequel.sqlite(':memory:') do |database|
      database.create_table(:legacy_gates) { String :value }
      legacy_gate_class = Class.new(Sequel::Model(database[:legacy_gates]))

      expect { described_class.new(gate_class: legacy_gate_class) }
        .to output(described_class::VALUE_TO_TEXT_WARNING).to_stderr
    end
  end

  context 'requiring "flipper-sequel"' do
    before do
      Flipper.configuration = nil
      Flipper.instance = nil

      silence { load 'flipper/adapters/sequel.rb' }
    end

    it 'configures itself' do
      expect(Flipper.adapter.adapter).to be_a(Flipper::Adapters::Sequel)
    end

    it "defines #flipper_id on Sequel::Model" do
      expect(Sequel::Model.ancestors).to include(Flipper::Identifier)
    end

    it "defines #flipper_properties on Sequel::Model" do
      expect(Sequel::Model.ancestors).to include(Flipper::Model::Sequel)
    end
  end
end
