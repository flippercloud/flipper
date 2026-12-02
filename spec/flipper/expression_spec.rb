require 'flipper/expression'

RSpec.describe Flipper::Expression do
  describe "#build" do
    it "raises UnknownFunction, a NameError, for an expression it does not know" do
      expect {
        described_class.build({"Unreleased" => [1]})
      }.to raise_error(Flipper::Expression::UnknownFunction, /uninitialized constant Flipper::Expressions::Unreleased/) { |error|
        expect(error).to be_a(NameError)
      }
    end

    ["Integer", "Object", "Kernel", "Flipper::Expressions::Equal"].each do |name|
      it "raises UnknownFunction for #{name}, which is not defined on Flipper::Expressions" do
        expect {
          described_class.build({name => [1]})
        }.to raise_error(Flipper::Expression::UnknownFunction) { |error|
          expect(error.name).to eq(name.to_sym)
        }
      end
    end

    it "can build Equal" do
      expression = described_class.build({
        "Equal" => [
          "basic",
          "basic",
        ]
      })

      expect(expression).to be_instance_of(Flipper::Expression)
      expect(expression.function).to be(Flipper::Expressions::Equal)
      expect(expression.args).to eq([
        Flipper.constant("basic"),
        Flipper.constant("basic"),
      ])
    end

    it "can build GreaterThanOrEqualTo" do
      expression = described_class.build({
        "GreaterThanOrEqualTo" => [
          2,
          1,
        ]
      })

      expect(expression).to be_instance_of(Flipper::Expression)
      expect(expression.function).to be(Flipper::Expressions::GreaterThanOrEqualTo)
      expect(expression.args).to eq([
        Flipper.constant(2),
        Flipper.constant(1),
      ])
    end

    it "can build GreaterThan" do
      expression = described_class.build({
        "GreaterThan" => [
          2,
          1,
        ]
      })

      expect(expression).to be_instance_of(Flipper::Expression)
      expect(expression.function).to be(Flipper::Expressions::GreaterThan)
      expect(expression.args).to eq([
        Flipper.constant(2),
        Flipper.constant(1),
      ])
    end

    it "can build LessThanOrEqualTo" do
      expression = described_class.build({
        "LessThanOrEqualTo" => [
          2,
          1,
        ]
      })

      expect(expression).to be_instance_of(Flipper::Expression)
      expect(expression.function).to be(Flipper::Expressions::LessThanOrEqualTo)
      expect(expression.args).to eq([
        Flipper.constant(2),
        Flipper.constant(1),
      ])
    end

    it "can build LessThan" do
      expression = described_class.build({
        "LessThan" => [2, 1]
      })

      expect(expression).to be_instance_of(Flipper::Expression)
      expect(expression.function).to be(Flipper::Expressions::LessThan)
      expect(expression.args).to eq([
        Flipper.constant(2),
        Flipper.constant(1),
      ])
    end

    it "can build NotEqual" do
      expression = described_class.build({
        "NotEqual" => [
          "basic",
          "plus",
        ]
      })

      expect(expression).to be_instance_of(Flipper::Expression)
      expect(expression.function).to be(Flipper::Expressions::NotEqual)
      expect(expression.args).to eq([
        Flipper.constant("basic"),
        Flipper.constant("plus"),
      ])
    end

    it "can build Number" do
      expression = described_class.build(1)

      expect(expression).to be_instance_of(Flipper::Expression::Constant)
      expect(expression.value).to eq(1)
    end

    it "can build Percentage" do
      expression = described_class.build({
        "Percentage" => [1]
      })

      expect(expression).to be_instance_of(Flipper::Expression)
      expect(expression.function).to be(Flipper::Expressions::Percentage)
      expect(expression.args).to eq([Flipper.constant(1)])
    end

    it "can build PercentageOfActors" do
      expression = described_class.build({
        "PercentageOfActors" => [
          "User;1",
          40,
        ]
      })

      expect(expression).to be_instance_of(Flipper::Expression)
      expect(expression.function).to be(Flipper::Expressions::PercentageOfActors)
      expect(expression.args).to eq([
        Flipper.constant("User;1"),
        Flipper.constant(40),
      ])
    end

    it "can build String" do
      expression = described_class.build("basic")

      expect(expression).to be_instance_of(Flipper::Expression::Constant)
      expect(expression.value).to eq("basic")
    end

    it "can build Property" do
      expression = described_class.build({
        "Property" => ["flipper_id"]
      })

      expect(expression).to be_instance_of(Flipper::Expression)
      expect(expression.function).to be(Flipper::Expressions::Property)
      expect(expression.args).to eq([Flipper.constant("flipper_id")])
    end

    it "can build SemVer" do
      expression = described_class.build({
        "SemVer" => ["2.3.1"]
      })

      expect(expression).to be_instance_of(Flipper::Expression)
      expect(expression.function).to be(Flipper::Expressions::SemVer)
      expect(expression.args).to eq([Flipper.constant("2.3.1")])
    end

    it "can build a single function argument without an array" do
      expression = described_class.build({
        "Number" => { "Property" => "age" }
      })

      expect(expression).to eq(described_class.build({ "Number" => [{ "Property" => ["age"] }] }))
      expect(expression.value).to eq({ "Number" => [{ "Property" => ["age"] }] })
    end
  end

  describe "#eql?" do
    it "returns true for same class and args" do
      expression = described_class.build("foo")
      other = described_class.build("foo")
      expect(expression.eql?(other)).to be(true)
    end

    it "returns false for different class" do
      expression = described_class.build("foo")
      other = Object.new
      expect(expression.eql?(other)).to be(false)
    end

    it "returns false for different args" do
      expression = described_class.build("foo")
      other = described_class.build("bar")
      expect(expression.eql?(other)).to be(false)
    end
  end

  describe "#==" do
    it "returns true for same class and args" do
      expression = described_class.build("foo")
      other = described_class.build("foo")
      expect(expression == other).to be(true)
    end

    it "returns false for different class" do
      expression = described_class.build("foo")
      other = Object.new
      expect(expression == other).to be(false)
    end

    it "returns false for different args" do
      expression = described_class.build("foo")
      other = described_class.build("bar")
      expect(expression == other).to be(false)
    end
  end

  describe "#hash" do
    it "matches for equal expressions and constants" do
      expect(Flipper.property(:plan).eq("basic").hash).to eq(Flipper.property(:plan).eq("basic").hash)
      expect(described_class.build("foo").hash).to eq(described_class.build("foo").hash)
    end

    it "matches for equal integer and float constants" do
      expect(described_class.build(1).hash).to eq(described_class.build(1.0).hash)
    end

    it "lets uniq collapse equal expressions" do
      expressions = [
        Flipper.property(:plan).eq("basic"),
        Flipper.property(:plan).eq("basic"),
        described_class.build("foo"),
        described_class.build("foo"),
      ]
      expect(expressions.uniq.size).to eq(2)
    end
  end

  describe "#empty_groups?" do
    it "returns true for an empty group" do
      expect(described_class.build({"Any" => []}).empty_groups?).to be(true)
      expect(described_class.build({"All" => []}).empty_groups?).to be(true)
    end

    it "returns true for a nested empty group" do
      expression = described_class.build({
        "Any" => [{"Equal" => [{"Property" => ["plan"]}, "basic"]}, {"All" => []}],
      })
      expect(expression.empty_groups?).to be(true)
    end

    it "returns false for groups with conditions" do
      expression = described_class.build({
        "Any" => [{"All" => [{"Equal" => [{"Property" => ["plan"]}, "basic"]}]}],
      })
      expect(expression.empty_groups?).to be(false)
    end

    it "returns false for a condition" do
      expression = described_class.build({"Equal" => [{"Property" => ["plan"]}, "basic"]})
      expect(expression.empty_groups?).to be(false)
    end
  end

  describe "#prune_empty_groups" do
    let(:condition) { {"Equal" => [{"Property" => ["plan"]}, "basic"]} }

    it "returns nil when no conditions remain" do
      expect(described_class.build({"Any" => []}).prune_empty_groups).to be(nil)
      expect(described_class.build({"All" => []}).prune_empty_groups).to be(nil)
      expect(described_class.build({"Any" => [{"All" => []}]}).prune_empty_groups).to be(nil)
    end

    it "removes an empty All from an All parent" do
      expression = described_class.build({"All" => [condition, {"All" => []}]})
      expect(expression.prune_empty_groups).to eq(described_class.build({"All" => [condition]}))
    end

    it "removes an empty Any from an Any parent" do
      expression = described_class.build({"Any" => [condition, {"Any" => []}]})
      expect(expression.prune_empty_groups).to eq(described_class.build({"Any" => [condition]}))
    end

    it "keeps an empty Any inside an All because removal would broaden" do
      expression = described_class.build({"All" => [condition, {"Any" => []}]})
      expect(expression.prune_empty_groups).to eq(expression)
    end

    it "removes an empty All from an Any parent" do
      expression = described_class.build({"Any" => [condition, {"All" => []}]})
      expect(expression.prune_empty_groups).to eq(described_class.build({"Any" => [condition]}))
    end

    it "prunes removable groups even when a sibling cannot be removed" do
      expression = described_class.build({
        "All" => [{"All" => [condition, {"All" => []}]}, {"Any" => []}],
      })
      expected = described_class.build({
        "All" => [{"All" => [condition]}, {"Any" => []}],
      })
      expect(expression.prune_empty_groups).to eq(expected)
    end

    it "prunes a removable group nested inside a constant-false group" do
      expression = described_class.build({
        "All" => [condition, {"All" => [{"Any" => []}, {"All" => []}]}],
      })
      expected = described_class.build({
        "All" => [condition, {"All" => [{"Any" => []}]}],
      })
      expect(expression.prune_empty_groups).to eq(expected)
    end

    it "returns a condition untouched" do
      expression = described_class.build(condition)
      expect(expression.prune_empty_groups).to eq(expression)
    end
  end

  describe "#always_true?" do
    it "returns true for an empty All" do
      expect(described_class.build({"All" => []}).always_true?).to be(true)
    end

    it "returns true for an empty All inside an Any" do
      expression = described_class.build({
        "Any" => [{"Equal" => [{"Property" => ["plan"]}, "basic"]}, {"All" => []}],
      })
      expect(expression.always_true?).to be(true)
    end

    it "returns false for an empty Any" do
      expect(described_class.build({"Any" => []}).always_true?).to be(false)
    end

    it "returns false for conditional expressions" do
      expression = described_class.build({"Equal" => [{"Property" => ["plan"]}, "basic"]})
      expect(expression.always_true?).to be(false)
    end
  end

  describe "#evaluate with a cast it can't read" do
    let(:unreadable) { { properties: { "created_at" => "not a time" } } }

    it "fails NotEqual and Equal" do
      not_equal = described_class.build({"NotEqual" => [{"Time" => {"Property" => "created_at"}}, {"Time" => "2026-11-01T09:30:00Z"}]})
      equal = described_class.build({"Equal" => [{"Time" => {"Property" => "created_at"}}, {"Time" => {"Property" => "created_at"}}]})

      expect(not_equal.evaluate(unreadable)).to be(false)
      expect(equal.evaluate(unreadable)).to be(false)
    end

    it "fails comparisons through a cast around it" do
      expression = described_class.build({"LessThan" => [{"Number" => {"Time" => {"Property" => "created_at"}}}, 1_793_525_400]})
      expect(expression.evaluate(unreadable)).to be(false)
    end

    it "returns nil for the cast itself and passes nil to other functions" do
      expect(described_class.build({"Number" => {"Time" => {"Property" => "created_at"}}}).evaluate(unreadable)).to be_nil
      expect(described_class.build({"String" => {"Time" => {"Property" => "created_at"}}}).evaluate(unreadable)).to eq("")
      expect(described_class.build({"Any" => [{"Time" => {"Property" => "created_at"}}]}).evaluate(unreadable)).to be(false)
    end

    it "still compares a missing property without a cast as nil" do
      expression = described_class.build({"NotEqual" => [{"Property" => "plan"}, "basic"]})
      expect(expression.evaluate(properties: {})).to be(true)
    end

    it "keeps the gate closed through Flipper.enabled?" do
      flipper = Flipper.new(Flipper::Adapters::Memory.new)
      flipper.enable_expression :new_ui, Flipper.time(Flipper.property(:created_at)).neq(Flipper.time("2026-11-01T09:30:00Z"))

      ["not a time", "2026-11-01T09:30:00 America/Chicago", nil].each do |created_at|
        actor = Flipper::Actor.new("User;1", "created_at" => created_at)
        expect(flipper.enabled?(:new_ui, actor)).to be(false), "expected #{created_at.inspect} to be false"
      end
      expect(flipper.enabled?(:new_ui, Flipper::Actor.new("User;1", "created_at" => "2026-11-02T09:30:00Z"))).to be(true)
    end
  end
end
