RSpec.describe Flipper::Expressions::Time do
  let(:time) { Time.now.round }

  describe "#call" do
    it "returns time for #to_s format" do
      expect(described_class.call(time.to_s)).to eq(time)
    end

    it "returns time for #iso8601 format" do
      expect(described_class.call(time.iso8601)).to eq(time)
    end

    it "returns time for epoch integer" do
      expect(described_class.call(time.to_i)).to eq(Time.at(time.to_i).utc)
    end

    it "returns time for epoch float" do
      expect(described_class.call(time.to_f)).to be_within(0.001).of(time)
    end

    it "returns utc for string input" do
      expect(described_class.call(time.to_s).utc?).to be(true)
    end

    it "returns utc for numeric input" do
      expect(described_class.call(time.to_i).utc?).to be(true)
    end

    it "returns utc time for Time input" do
      result = described_class.call(time.getlocal("+09:00"))
      expect(result).to eq(time)
      expect(result.utc?).to be(true)
    end

    it "leaves the Time it was given in its own zone" do
      value = time.getlocal("+09:00")
      described_class.call(value)
      expect(value.utc_offset).to eq(9 * 3600)
    end

    it "returns time for DateTime input" do
      expect(described_class.call(time.to_datetime)).to eq(time)
    end

    it "returns time for DateTime input with an offset" do
      datetime = DateTime.new(2026, 11, 1, 9, 30, 0, "-05:00")
      expect(described_class.call(datetime)).to eq(::Time.utc(2026, 11, 1, 14, 30))
    end

    it "keeps fractional seconds and second-level offsets for DateTime input" do
      datetime = DateTime.new(2026, 11, 1, 14, 30, Rational(1, 2), Rational(5 * 3600 + 30 * 60 + 45, 86_400))
      expect(described_class.call(datetime)).to eq(::Time.utc(2026, 11, 1, 8, 59, Rational(31, 2)))
    end

    context "outside a UTC server time zone" do
      around do |example|
        original = ENV["TZ"]
        ENV["TZ"] = "America/New_York"
        example.run
      ensure
        ENV["TZ"] = original
      end

      it "returns midnight UTC for Date input" do
        result = described_class.call(Date.new(2026, 11, 1))
        expect(result).to eq(::Time.utc(2026, 11, 1))
        expect(result.utc?).to be(true)
      end

      it "reads a string without an offset as UTC" do
        expect(described_class.call("2026-11-01T09:30")).to eq(::Time.utc(2026, 11, 1, 9, 30))
        expect(described_class.call("2026-11-01")).to eq(::Time.utc(2026, 11, 1))
      end
    end

    it "keeps the offset and fractional seconds of a string" do
      expect(described_class.call("2026-11-01T09:30:00.5-05:00")).to eq(::Time.utc(2026, 11, 1, 14, 30, Rational(1, 2)))
    end

    it "reads string dates in the proleptic Gregorian calendar, like ISO 8601" do
      expect(described_class.call("1582-10-04T09:30:00Z")).to eq(::Time.utc(1582, 10, 4, 9, 30))
      expect(described_class.call("1582-10-10T09:30:00Z")).to eq(::Time.utc(1582, 10, 10, 9, 30))
    end

    it "reads a zone abbreviation in a string" do
      expect(described_class.call("2026-11-01T09:30:00 EST")).to eq(::Time.utc(2026, 11, 1, 14, 30))
    end

    it "returns nil for values that aren't times" do
      [nil, true, {}, [], "", "not a time", "2026-13-45", Float::INFINITY, Float::NAN].each do |value|
        expect(described_class.call(value)).to be_nil
      end
    end

    it "returns nil for a string with a zone it can't read instead of reading it as UTC" do
      [
        "2026-11-01T09:30:00 America/Chicago",
        "2026-11-01T09:30:00 garbage",
        "2026-11-01T09:30:00+05:99",
        "2026-11-01T09:30:00+0599",
        "2026-11-01T09:30:00+24:01",
        "2026-11-01T09:30:00+2401",
        "2026-11-01T09:30:00+24:00",
      ].each do |value|
        expect(described_class.call(value)).to be_nil, "expected #{value.inspect} to be nil"
      end
    end

    it "reads the offsets and zones that Time and DateTime write" do
      expect(described_class.call("2026-11-01 09:30:00 -0500")).to eq(::Time.utc(2026, 11, 1, 14, 30))
      expect(described_class.call("2026-11-01T09:30:00+05:30:15")).to eq(::Time.utc(2026, 11, 1, 3, 59, 45))
      expect(described_class.call("2026-11-01T09:30:00-23:59")).to eq(::Time.utc(2026, 11, 2, 9, 29))
      expect(described_class.call("Sun, 01 Nov 2026 09:30:00 GMT")).to eq(::Time.utc(2026, 11, 1, 9, 30))
      expect(described_class.call("Sun, 01 Nov 2026 09:30:00.000000000 CST -06:00")).to eq(::Time.utc(2026, 11, 1, 15, 30))
    end

    it "reads a leap second as the second before it, like DateTime.parse" do
      expect(described_class.call("2026-12-31T23:59:60Z")).to eq(::Time.utc(2026, 12, 31, 23, 59, 59))
    end

    it "fills in a partial date like DateTime.parse" do
      expect(described_class.call("Nov 1 09:30")).to eq(DateTime.parse("Nov 1 09:30").to_time.utc)
    end

    it "returns nil instead of raising for badly encoded or overlong strings" do
      ["2026-11-01T09:30:00Z\xFF", "2026-11-01T09:30:00Z".encode("UTF-16LE"), "2026-11-01T09:30:00Z" * 10].each do |value|
        expect(described_class.call(value)).to be_nil
      end
    end
  end

  describe "shared examples" do
    examples = Flipper::Typecast.from_json(FlipperRoot.join("spec/fixtures/expressions/Time.json").read)

    examples.fetch("valid").each do |example|
      it "evaluates #{Flipper::Typecast.to_json(example["expression"])} with #{Flipper::Typecast.to_json(example["context"] || {})}" do
        context = (example["context"] || {}).transform_keys(&:to_sym)
        result = Flipper::Expression.build(example["expression"]).evaluate(context)
        expect(example["result"]["enum"]).to include(result)
      end
    end
  end
end
