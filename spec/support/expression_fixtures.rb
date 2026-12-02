# Runs the shared examples vendored from flippercloud/expressions, like
# spec/fixtures/expressions/Time.json, against Flipper::Expression.
RSpec.shared_examples "the shared expression examples" do |name|
  examples = Flipper::Typecast.from_json(FlipperRoot.join("spec/fixtures/expressions/#{name}.json").read)

  examples.fetch("valid").each do |example|
    it "evaluates #{Flipper::Typecast.to_json(example["expression"])} with #{Flipper::Typecast.to_json(example["context"] || {})}" do
      context = (example["context"] || {}).transform_keys(&:to_sym)
      result = Flipper::Expression.build(example["expression"]).evaluate(context)
      expect(example["result"]["enum"]).to include(result)
    end
  end
end
