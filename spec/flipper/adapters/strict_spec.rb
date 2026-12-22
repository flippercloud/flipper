RSpec.describe Flipper::Adapters::Strict do
  let(:flipper) { Flipper.new(subject) }
  let(:feature) { flipper[:unknown] }

  it_should_behave_like 'a flipper adapter' do
    subject { described_class.new(Flipper::Adapters::Memory.new, :noop) }
  end

  it_should_behave_like 'an adapter that stores its sync version' do
    subject { described_class.new(Flipper::Adapters::Memory.new, :noop) }
  end

  [true, :raise].each do |handler|
    context "handler = #{handler}" do
      subject { described_class.new(Flipper::Adapters::Memory.new, handler) }

      context "#get" do
        it "raises an error for unknown feature" do
          expect { subject.get(feature) }.to raise_error(Flipper::Adapters::Strict::NotFound)
        end
      end

      context "#get_multi" do
        it "raises an error for unknown feature" do
          expect { subject.get_multi([feature]) }.to raise_error(Flipper::Adapters::Strict::NotFound)
        end
      end

      context "#add" do
        it "raises an error for unknown feature" do
          expect { subject.add(feature) }.to raise_error(Flipper::Adapters::Strict::NotFound)
        end
      end
    end
  end

  context "handler = :warn" do
    subject { described_class.new(Flipper::Adapters::Memory.new, :warn) }

    context "#get" do
      it "warns for unknown feature" do
        expect(capture_output { subject.get(feature) }).to match(/Could not find feature "unknown"/)
      end
    end

    context "#get_multi" do
      it "warns for unknown feature" do
        expect(capture_output { subject.get_multi([feature]) }).to match(/Could not find feature "unknown"/)
      end
    end

    context "#add" do
      it "warns for unknown feature" do
        expect(capture_output { subject.add(feature) }).to match(/Could not find feature "unknown"/)
      end
    end
  end

  context "handler = Block" do
    let(:unknown_features) { [] }
    subject do
      described_class.new(Flipper::Adapters::Memory.new) { |feature| unknown_features << feature.key}
    end


    context "#get" do
      it "calls block for unknown feature" do
        subject.get(feature)
        expect(unknown_features).to eq(["unknown"])
      end
    end

    context "#get_multi" do
      it "calls block for unknown feature" do
        subject.get_multi([flipper[:foo], flipper[:bar]])
        expect(unknown_features).to eq(["foo", "bar"])
      end
    end

    context "#add" do
      it "calls block for unknown feature" do
        subject.add(feature)
        expect(unknown_features).to eq(["unknown"])
      end
    end
  end

  describe ".with_sync_mode" do
    subject { described_class.new(Flipper::Adapters::Memory.new, :raise) }

    it "bypasses strict checks for add" do
      described_class.with_sync_mode do
        expect { subject.add(feature) }.not_to raise_error
      end
    end

    it "bypasses strict checks for get" do
      described_class.with_sync_mode do
        expect { subject.get(feature) }.not_to raise_error
      end
    end

    it "bypasses strict checks for get_multi" do
      described_class.with_sync_mode do
        expect { subject.get_multi([feature]) }.not_to raise_error
      end
    end

    it "restores previous sync mode after block" do
      described_class.with_sync_mode do
        # inside sync mode
      end
      expect { subject.add(feature) }.to raise_error(Flipper::Adapters::Strict::NotFound)
    end

    it "restores previous sync mode even on error" do
      begin
        described_class.with_sync_mode do
          raise "boom"
        end
      rescue RuntimeError
      end
      expect { subject.add(feature) }.to raise_error(Flipper::Adapters::Strict::NotFound)
    end
  end

  describe ".adding" do
    subject { described_class.new(Flipper::Adapters::Memory.new, :raise) }

    it "lets add create the feature being added" do
      described_class.adding(feature.key) do
        expect { subject.add(feature) }.not_to raise_error
      end
      expect(subject.features).to eq(Set[feature.key])
    end

    it "keeps other features and reads strict" do
      other = flipper[:other]
      described_class.adding(feature.key) do
        expect { subject.add(other) }.to raise_error(Flipper::Adapters::Strict::NotFound)
        expect { subject.get(other) }.to raise_error(Flipper::Adapters::Strict::NotFound)
        expect { subject.get_multi([other]) }.to raise_error(Flipper::Adapters::Strict::NotFound)
      end
    end

    it "restores the previous key after the block, even on error" do
      begin
        described_class.adding(feature.key) { raise "boom" }
      rescue RuntimeError
      end
      expect { subject.add(feature) }.to raise_error(Flipper::Adapters::Strict::NotFound)
    end
  end

  describe "#get_multi" do
    let(:memory) { Flipper::Adapters::Memory.new }
    subject { described_class.new(memory, :raise) }

    it "fetches the feature list once across multiple features" do
      features = [flipper[:foo], flipper[:bar], flipper[:baz]]
      features.each { |f| memory.add(f) }

      expect(memory).to receive(:features).once.and_call_original
      subject.get_multi(features)
    end

    it "does not fetch the feature list when given no features" do
      expect(memory).not_to receive(:features)
      expect(subject.get_multi([])).to eq({})
    end

    it "does not fetch the feature list in sync mode" do
      expect(memory).not_to receive(:features)
      described_class.with_sync_mode do
        subject.get_multi([flipper[:foo], flipper[:bar]])
      end
    end
  end
end
