require "flipper/cli"
require "open3"
require "rbconfig"

RSpec.describe Flipper::CLI do
  let(:stdout) { StringIO.new }
  let(:stderr) { StringIO.new }
  let(:cli) { Flipper::CLI.new(stdout: stdout, stderr: stderr) }

  Result = Struct.new(:status, :stdout, :stderr, keyword_init: true)

  before do
    # Pretend stdout/stderr are TTYs for the in-process CLI.
    allow(stdout).to receive(:tty?).and_return(true)
    allow(stderr).to receive(:tty?).and_return(true)
  end

  around(:example, :color_output) do |example|
    previous_term, previous_no_color = ENV.values_at('TERM', 'NO_COLOR')
    ENV['TERM'] = 'xterm'
    ENV.delete('NO_COLOR')
    example.run
  ensure
    ENV['TERM'], ENV['NO_COLOR'] = previous_term, previous_no_color
  end

  # Infer the command from the description
  let(:argv) do
    descriptions = self.class.parent_groups.map {|g| g.metadata[:description_args] }.reverse.flatten.drop(1)
    descriptions.map { |arg| Shellwords.split(arg) }.flatten
  end

  subject { run_cli(argv) }

  def run_cli(argv)
    status = 0

    begin
      cli.run(argv)
    rescue SystemExit => e
      status = e.status
    end

    Result.new(status: status, stdout: stdout.string, stderr: stderr.string)
  end

  before do
    ENV["FLIPPER_REQUIRE"] = "./spec/fixtures/environment"
  end

  describe "enable" do
    describe "feature" do
      it 'prints the enabled state in green', :color_output do
        expect(subject).to have_attributes(status: 0, stdout: /feature.*\e\[32m.*enabled/)
        expect(Flipper).to be_enabled(:feature)
      end
    end

    describe "-a User;1 feature" do
      it 'prints the actor state in yellow', :color_output do
        expect(subject).to have_attributes(status: 0, stdout: /feature.*\e\[33m.*enabled.*User;1/m)
        expect(Flipper).to be_enabled(:feature, Flipper::Actor.new("User;1"))
      end
    end

    describe "feature -g admins" do
      it do
        expect(subject).to have_attributes(status: 0, stdout: /feature.*enabled.*admins/m)
        expect(Flipper.feature('feature').enabled_groups.map(&:name)).to eq([:admins])
      end
    end

    describe "feature -p 30" do
      it do
        expect(subject).to have_attributes(status: 0, stdout: /feature.*enabled.*30% of actors/m)
        expect(Flipper.feature('feature').percentage_of_actors_value).to eq(30)
      end
    end

    describe "feature -t 50" do
      it do
        expect(subject).to have_attributes(status: 0, stdout: /feature.*enabled.*50% of time/m)
        expect(Flipper.feature('feature').percentage_of_time_value).to eq(50)
      end
    end

    describe "feature -p 1/2 -t 1/4" do
      it do
        expect(subject).to have_attributes(status: 0, stdout: /0\.5% of actors.*0\.25% of time/m)
        expect(Flipper.feature('feature').percentage_of_actors_value).to eq(0.5)
        expect(Flipper.feature('feature').percentage_of_time_value).to eq(0.25)
      end
    end

    describe %|feature -x '{"Equal":[{"Property":"flipper_id"},"User;1"]}'| do
      it do
        expect(subject).to have_attributes(status: 0, stdout: /feature.*enabled.*User;1/m)
        expect(Flipper.feature('feature').expression.value).to eq({ "Equal" => [ { "Property" => ["flipper_id"] }, "User;1" ] })
      end
    end

    describe "feature -p nope" do
      it { should have_attributes(status: 1, stderr: /invalid argument: -p nope/) }
    end

    describe "feature -p" do
      it { should have_attributes(status: 1, stderr: /missing argument: -p/) }
    end

    describe "feature -p 150" do
      it do
        expect(subject).to have_attributes(status: 1, stderr: /invalid argument.*less than or equal to 100/)
        expect(Flipper.features).to be_empty
      end
    end

    describe "feature -t -1" do
      it { should have_attributes(status: 1, stderr: /invalid argument.*positive number/) }
    end

    ["-p 1/0", "-t 1/0"].each do |option|
      describe "feature -a User;1 #{option}" do
        it do
          expect(subject).to have_attributes(status: 1, stdout: "", stderr: "invalid argument: percentage denominator must not be zero\n")
          expect(Flipper.features).to be_empty
        end
      end
    end

    describe %|feature -x '{"Nope":[]}'| do
      it { should have_attributes(status: 1, stderr: /Invalid expression.*Nope/m) }
    end

    describe %|feature -x invalid_json| do
      it do
        expect(subject).to have_attributes(status: 1, stderr: /JSON parse error/m)
      end
    end

    describe %|feature -x '{}'| do
      it do
        expect(subject).to have_attributes(status: 1, stderr: /Invalid expression/m)
      end
    end

    describe %|feature -a User;1 -x '{"All":[]}'| do
      it do
        expect(subject).to have_attributes(status: 1, stderr: /\AInvalid expression: .*empty Any\/All groups/)
        expect(Flipper.features).to be_empty
      end
    end

    describe %|feature -x 5| do
      it { should have_attributes(status: 1, stderr: /\AInvalid expression: 5 is not an expression/) }
    end
  end

  describe "disable" do
    describe "feature" do
      before { Flipper.enable :feature }

      it do
        expect(subject).to have_attributes(status: 0, stdout: /feature.*disabled/)
        expect(Flipper).not_to be_enabled(:feature)
      end
    end

    describe "feature -g admins" do
      before { Flipper.enable_group(:feature, :admins) }

      it do
        expect(subject).to have_attributes(status: 0, stdout: /feature.*disabled/)
        expect(Flipper.feature('feature').enabled_groups).to be_empty
      end
    end

    describe %|feature -x '{"All":[]}'| do
      before { Flipper.enable_expression(:feature, Flipper.property(:plan).eq("basic")) }

      it do
        expect(subject).to have_attributes(status: 0, stdout: /feature.*disabled/)
        expect(Flipper.feature('feature').expression).to be_nil
      end
    end

    describe %|feature -x 5| do
      it { should have_attributes(status: 1, stderr: /\AInvalid expression: 5 is not an expression/) }
    end
  end

  describe "list" do
    before do
      Flipper.enable :foo
      Flipper.disable :bar
    end

    it "lists features" do
      expect(subject).to have_attributes(status: 0, stdout: /foo.*enabled/)
      expect(subject).to have_attributes(status: 0, stdout: /bar.*disabled/)
    end
  end

  ["-h", "--help", "help"].each do |arg|
    describe arg do
      it { should have_attributes(status: 0, stdout: /Usage: flipper/) }

      it "should list subcommands" do
        %w(enable disable list).each do |subcommand|
          expect(subject.stdout).to match(/#{subcommand}/)
        end
      end
    end
  end

  describe "help enable" do
    it { should have_attributes(status: 0, stdout: /Usage: flipper enable \[options\] <feature>/) }
    it { should have_attributes(stdout: /--expression=JSON/) }
  end

  describe "nope" do
    it { should have_attributes(status: 1, stderr: /Unknown command: nope/) }
  end

  describe "help nope" do
    it { should have_attributes(status: 1, stdout: /Usage: flipper/, stderr: /Unknown command: nope/) }
  end

  %w[enable disable show].each do |command|
    describe command do
      it { should have_attributes(status: 1, stdout: /Usage: flipper #{command} \[options\] <feature>/, stderr: /Missing feature name/) }
    end
  end

  describe "cloud nope" do
    it { should have_attributes(status: 1, stdout: /Usage: flipper cloud/, stderr: /Unknown command: cloud nope/) }
  end

  describe "--nope" do
    it { should have_attributes(status: 1, stderr: /invalid option: --nope/) }
  end

  describe "export" do
    before do
      Flipper.enable :search
      Flipper.disable :analytics
    end

    it "outputs valid JSON export" do
      expect(subject).to have_attributes(status: 0)
      data = JSON.parse(subject.stdout)
      expect(data["version"]).to eq(1)
      expect(data["features"]).to have_key("search")
      expect(data["features"]).to have_key("analytics")
    end
  end

  cloud_help = /Usage: flipper cloud <command>\n\nCommands:\n  migrate +Migrate features.*\n  push +Push features/

  ["cloud", "help cloud"].each do |command|
    describe command do
      it { should have_attributes(status: 0, stdout: cloud_help) }
    end
  end

  # Help never loads the app, so it also works outside one.
  context "outside an app" do
    before { ENV["FLIPPER_REQUIRE"] = "./spec/fixtures/missing_environment" }

    enable_help = /Usage: flipper enable \[options\] <feature>\n.*--expression=JSON/m

    {
      "enable --help" => enable_help,
      "enable -h" => enable_help,
      "enable search --help" => enable_help,
      "show -h" => /Usage: flipper show \[options\] <feature>/,
      "list --help" => /Usage: flipper list/,
      "cloud --help" => cloud_help,
      "cloud push --help" => cloud_help,
    }.each do |command, usage|
      it "prints help for #{command}" do
        expect(run_cli(Shellwords.split(command))).to have_attributes(status: 0, stdout: usage, stderr: "")
      end
    end

    [%w[enable -- --help], %w[enable -a --help feature], %w[enable --actor -h feature], %w[disable -g --help feature]].each do |argv|
      it "treats --help as an argument in #{argv.join(" ")}" do
        expect(run_cli(argv)).to have_attributes(status: 1, stderr: /cannot load such file/)
      end
    end

    it "still prints help after an option with an attached value" do
      expect(run_cli(%w[enable --actor=User;1 --help])).to have_attributes(status: 0, stdout: enable_help)
    end
  end

  describe "cloud migrate" do
    before do
      Flipper.enable :search
      require 'flipper/cloud/migrate'
      allow(Flipper::Cloud).to receive(:migrate).and_return(
        Flipper::Cloud::MigrateResult.new(code: 200, url: "https://www.flippercloud.io/cloud/setup/abc123")
      )
    end

    it "prints instructions and the cloud URL" do
      expect(cli).not_to receive(:system)

      expect(subject).to have_attributes(
        status: 0,
        stdout: /Open this URL in your browser to finish migrating your features:\nhttps:\/\/www\.flippercloud\.io/
      )
    end

    it "does not open URLs returned by the migration API" do
      allow(Flipper::Cloud).to receive(:migrate).and_return(
        Flipper::Cloud::MigrateResult.new(code: 200, url: "file:///Applications/Calculator.app")
      )
      expect(cli).not_to receive(:system)

      expect(subject).to have_attributes(status: 0, stdout: %r{file:///Applications/Calculator.app})
    end
  end

  describe "cloud push test-token" do
    before do
      Flipper.enable :search
      require 'flipper/cloud/migrate'
      allow(Flipper::Cloud).to receive(:push).and_return(
        Flipper::Cloud::MigrateResult.new(code: 204, url: nil)
      )
    end

    it "prints success message" do
      expect(subject).to have_attributes(status: 0, stdout: /Successfully pushed/)
      expect(Flipper::Cloud).to have_received(:push).with("test-token", Flipper)
    end
  end

  describe "cloud push" do
    let(:argv) { %w[cloud push] }
    let(:stdin) { StringIO.new }

    around do |example|
      original, $stdin = $stdin, stdin
      example.run
    ensure
      $stdin = original
    end

    before do
      require 'flipper/cloud/migrate'
      allow(Flipper::Cloud).to receive(:push).and_return(
        Flipper::Cloud::MigrateResult.new(code: 204, url: nil)
      )
    end

    context "from a terminal" do
      let(:stdin) { StringIO.new("secret-token\n") }

      before do
        allow(stdin).to receive(:tty?).and_return(true)
        allow(stdin).to receive(:noecho) { |&block| block.call(stdin) }
      end

      it "asks for the token without echoing it" do
        expect(subject).to have_attributes(status: 0, stdout: /Successfully pushed/, stderr: /Flipper Cloud token: /)
        expect(stdin).to have_received(:noecho)
        expect(Flipper::Cloud).to have_received(:push).with("secret-token", Flipper)
        expect(subject.stdout + subject.stderr).not_to include("secret-token")
      end
    end

    context "without a terminal" do
      it "prints usage and does not push" do
        expect(subject).to have_attributes(status: 1, stderr: /Usage: flipper cloud push \[token\]/)
        expect(Flipper::Cloud).not_to have_received(:push)
      end
    end
  end

  describe "show foo" do
    context "boolean" do
      before { Flipper.enable :foo }
      it { should have_attributes(status: 0, stdout: /foo.*enabled/) }
    end

    context "actors" do
      before { Flipper.enable_actor :foo, Flipper::Actor.new("User;1") }
      it { should have_attributes(status: 0, stdout: /User;1/) }
    end

    context "groups" do
      before { Flipper.enable_group :foo, :admins }
      it { should have_attributes(status: 0, stdout: /enabled.*admins/m) }
    end
  end

  describe "--version" do
    it { should have_attributes(status: 0, stdout: "flipper #{Flipper::VERSION}\n", stderr: "") }
  end

  describe "-v" do
    it { should have_attributes(status: 0, stdout: "flipper #{Flipper::VERSION}\n", stderr: "") }
  end

  it "runs without Bundler loaded, as after gem install flipper" do
    _, stderr, status = Bundler.with_unbundled_env do
      Open3.capture3(RbConfig.ruby, "-Ilib", "exe/flipper", "--help", chdir: File.expand_path("../..", __dir__))
    end

    expect(status).to be_success, stderr
  end
end
