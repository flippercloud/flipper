require 'optparse'
require 'bundler/vendored_thor'
require 'bundler/ui/shell'
require 'flipper/version'

module Flipper
  class CLI < OptionParser
    def self.run(argv = ARGV)
      new.run(argv)
    end

    # Path to the local Rails application's environment configuration.
    DEFAULT_REQUIRE = "./config/environment"

    attr_accessor :shell

    def initialize(stdout: $stdout, stderr: $stderr, shell: Bundler::Thor::Base.shell.new)
      super

      # Program is always flipper, no matter how it's invoked
      @program_name = 'flipper'
      self.version = Flipper::VERSION
      @require = ENV.fetch("FLIPPER_REQUIRE", DEFAULT_REQUIRE)
      @commands = {}

      # Extend whatever shell to support output redirection
      @shell = shell.extend(ShellOutput)
      shell.redirect(stdout: stdout, stderr: stderr)

      %w[enable disable].each do |action|
        command action do |c|
          c.banner = "Usage: #{c.program_name} [options] <feature>"
          c.description = "#{action.to_s.capitalize} a feature"

          values = []

          c.on('-a id', '--actor=id', "#{action} for an actor") do |id|
            values << Actor.new(id)
          end
          c.on('-g name', '--group=name', "#{action} for a group") do |name|
            values << Types::Group.new(name)
          end
          c.on('-p NUM', '--percentage-of-actors=NUM', Numeric, "#{action} for a percentage of actors") do |num|
            values << percentage(Types::PercentageOfActors, num)
          end
          c.on('-t NUM', '--percentage-of-time=NUM', Numeric, "#{action} for a percentage of time") do |num|
            values << percentage(Types::PercentageOfTime, num)
          end
          c.on('-x expressions', '--expression=JSON', "#{action} for the given expression") do |json|
            begin
              expression = Flipper::Expression.build(JSON.parse(json))

              # Check before anything is enabled, so a bad expression doesn't
              # leave the other values given with it half applied.
              raise ArgumentError, "#{expression.value.inspect} is not an expression" unless expression.is_a?(Flipper::Expression)
              if action == "enable" && expression.empty_groups?
                raise ArgumentError, "#{expression.value.inspect} contains empty Any/All groups"
              end

              values << expression
            rescue JSON::ParserError => e
              ui.error "JSON parse error #{e.message}"
              ui.trace(e)
              exit 1
            rescue ArgumentError, NameError => e
              ui.error "Invalid expression: #{e.message}"
              ui.trace(e)
              exit 1
            end
          end

          c.action do |feature|
            usage_error!(c.help, "Missing feature name") unless feature
            f = Flipper.feature(feature)

            if values.empty?
              f.send(action)
            else
              values.each { |value| f.send(action, value) }
            end

            ui.info feature_details(f)
          end
        end
      end

      command 'list' do |c|
        c.description = "List defined features"
        c.action do
          ui.info feature_summary(Flipper.features)
        end
      end

      command 'show' do |c|
        c.banner = "Usage: #{c.program_name} [options] <feature>"
        c.description = "Show a defined feature"
        c.action do |feature|
          usage_error!(c.help, "Missing feature name") unless feature
          ui.info feature_details(Flipper.feature(feature))
        end
      end

      command 'export' do |c|
        c.description = "Export features as JSON"
        c.action do
          export = Flipper.export(format: :json, version: 1)
          ui.info export.contents
        end
      end

      command 'cloud' do |c|
        c.description = "Flipper Cloud commands"
        c.banner = "Usage: #{c.program_name} <command>"
        c.separator ""
        c.separator "Commands:"
        c.separator "  migrate  Migrate features to a new Flipper Cloud account"
        c.separator "  push     Push features to an existing Flipper Cloud project (asks for the token)"
        c.action do |subcommand = nil, *args|
          require 'flipper/cloud/migrate'

          case subcommand
          when 'migrate'
            result = Flipper::Cloud.migrate(Flipper)
            if result.url
              ui.info "Migrating to Flipper Cloud..."
              ui.info "Open this URL in your browser to finish migrating your features:"
              ui.info result.url
            else
              message = "Migration failed (HTTP #{result.code})"
              message << ": #{result.message}" if result.message
              ui.error message
              exit 1
            end
          when 'push'
            token = args.first || prompt_for_cloud_token
            if token.to_s.empty?
              ui.error "Usage: flipper cloud push [token]"
              exit 1
            end
            result = Flipper::Cloud.push(token, Flipper)
            if result.code == 204
              ui.info "Successfully pushed features to Flipper Cloud"
            else
              message = "Push failed (HTTP #{result.code})"
              message << ": #{result.message}" if result.message
              ui.error message
              exit 1
            end
          when nil
            ui.info c.help
          else
            usage_error!(c.help, "Unknown command: cloud #{subcommand}")
          end
        end
      end

      command 'help' do |c|
        c.load_environment = false
        c.action do |command = nil|
          usage_error!(help, "Unknown command: #{command}") if command && !@commands[command]
          ui.info command ? @commands[command].help : help
        end
      end

      on_tail('-r path', "The path to load your application. Default: #{@require}") do |path|
        @require = path
      end

      # Options available on all commands
      on_tail('-h', '--help', 'Print help message') do
        ui.info help
        exit
      end

      on_tail('-v', '--version', 'Print version') do
        ui.info ver
        exit
      end

      # Set help documentation
      self.banner = "Usage: #{program_name} [options] <command>"
      separator ""
      separator "Commands:"

      pad = @commands.keys.map(&:length).max + 2
      @commands.each do |name, command|
        separator "  #{name.to_s.ljust(pad, " ")} #{command.description}" if command.description
      end

      separator ""
      separator "Options:"
    end

    def run(argv)
      command, *args = order(argv)

      if (cmd = @commands[command])
        # Print help before loading the app, so it works outside one too.
        if cmd.help_requested?(args)
          ui.info cmd.help
          exit
        end

        load_environment! if cmd.load_environment
        cmd.run(args)
      elsif command
        usage_error!(help, "Unknown command: #{command}")
      else
        ui.info help
      end
    rescue OptionParser::ParseError => e
      ui.error e.message
      exit 1
    end

    # Helper method to define a new command
    def command(name, &block)
      @commands[name] = Command.new(program_name: "#{program_name} #{name}")
      block.call(@commands[name])
    end

    # Build a percentage type, reporting an out of range value as a bad argument.
    def percentage(type, value)
      type.new(value)
    rescue ArgumentError => e
      raise OptionParser::InvalidArgument, e.message
    end

    # Print usage to stdout, the error to stderr, and exit non-zero.
    def usage_error!(usage, message)
      ui.info usage
      ui.error message
      exit 1
    end

    # Ask for the Cloud token without echoing it, so it stays out of shell
    # history and the process list. Returns nil when stdin isn't a terminal.
    def prompt_for_cloud_token
      return unless $stdin.tty?

      require "io/console"
      shell.stderr.print "Flipper Cloud token: "
      token = $stdin.noecho(&:gets)
      shell.stderr.puts
      token&.strip
    end

    def load_environment!
      ENV["FLIPPER_CLOUD_LOGGING_ENABLED"] ||= "false"
      require File.expand_path(@require)
      # Ensure all of flipper gets loaded if it hasn't already.
      require 'flipper'
    rescue LoadError => e
      ui.error e.message
      exit 1
    end

    def feature_summary(features)
      features = Array(features)
      padding = features.map { |f| f.key.to_s.length }.max

      features.map do |feature|
        summary = case feature.state
        when :on
          colorize("⏺ enabled", [:GREEN])
        when :off
          "⦸ disabled"
        else
            "#{colorize("◯ enabled", [:YELLOW])} for " + feature.enabled_gates.map do |gate|
            case gate.name
            when :actor
              pluralize feature.actors_value.size, 'actor', 'actors'
            when :group
              pluralize feature.groups_value.size, 'group', 'groups'
            when :percentage_of_actors
              "#{feature.percentage_of_actors_value}% of actors"
            when :percentage_of_time
              "#{feature.percentage_of_time_value}% of time"
            when :expression
              "an expression"
            end
          end.join(', ')
        end

        colorize("%-#{padding}s" % feature.key, [:BOLD, :WHITE]) + " is #{summary}"
      end.join("\n")
    end

    def feature_details(feature)
      summary = case feature.state
      when :on
        colorize("⏺ enabled", [:GREEN])
      when :off
        "⦸ disabled"
      else
        lines = feature.enabled_gates.map do |gate|
          case gate.name
          when :actor
            [ pluralize(feature.actors_value.size, 'actor', 'actors') ] +
            feature.actors_value.map { |actor| "- #{actor}" }
          when :group
            [ pluralize(feature.groups_value.size, 'group', 'groups') ] +
            feature.groups_value.map { |group| "  - #{group}" }
          when :percentage_of_actors
            "#{feature.percentage_of_actors_value}% of actors"
          when :percentage_of_time
            "#{feature.percentage_of_time_value}% of time"
          when :expression
            json = indent(JSON.pretty_generate(feature.expression_value), 2)
            "the expression: \n#{colorize(json, [:MAGENTA])}"
          end
        end

        "#{colorize("◯ conditionally enabled", [:YELLOW])} for:\n" +
        indent(lines.flatten.join("\n"), 2)
      end

      "#{colorize(feature.key, [:BOLD, :WHITE])} is #{summary}"
    end

    def pluralize(count, singular, plural)
      "#{count} #{count == 1 ? singular : plural}"
    end

    def colorize(text, colors)
      ui.add_color(text, *colors)
    end

    def ui
      @ui ||= Bundler::UI::Shell.new.tap do |ui|
        ui.shell = shell
      end
    end

    def indent(text, spaces)
      text.gsub(/^/, " " * spaces)
    end

    # Redirect the shell's output to the given stdout and stderr streams
    module ShellOutput
      attr_reader :stdout, :stderr

      def redirect(stdout: $stdout, stderr: $stderr)
        @stdout, @stderr = stdout, stderr
      end
    end

    class Command < OptionParser
      attr_accessor :description, :load_environment

      def initialize(program_name: nil)
        super()
        @program_name = program_name
        @load_environment = true
        @action = lambda { }
      end

      def run(argv)
        args = begin
          permute(argv)
        rescue ZeroDivisionError
          raise OptionParser::InvalidArgument, "percentage denominator must not be zero"
        end
        @action.call(*args)
      end

      def action(&block)
        @action = block
      end

      # Whether argv asks for help: -h or --help before any --, and not the
      # value of an option that takes one (enable -a --help is an actor).
      # Abbreviated (--act) and bundled (-ah) options aren't followed.
      def help_requested?(argv)
        argv = argv.take_while { |arg| arg != "--" }

        until argv.empty?
          arg = argv.shift
          return true if arg == "-h" || arg == "--help"

          switch = case arg
          when /\A--([^=]+)\z/ then search(:long, $1)
          when /\A-(\w)\z/ then search(:short, $1)
          end
          argv.shift if switch.is_a?(OptionParser::Switch::RequiredArgument)
        end

        false
      end
    end
  end
end
