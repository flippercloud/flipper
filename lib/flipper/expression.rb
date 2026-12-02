require "flipper/expression/builder"
require "flipper/expression/constant"

module Flipper
  class Expression
    include Builder

    PruneResult = Struct.new(:expression, :constant_value, keyword_init: true)
    private_constant :PruneResult

    # Casts return nil for a value they can't read, like a malformed time.
    # Evaluation swaps that nil for UNREADABLE, which fails every comparison
    # (even NotEqual) and makes any cast around it unreadable too. Every other
    # function, and the result of #evaluate, sees nil.
    UNREADABLE = Object.new.freeze
    CASTS = %w[Number SemVer Time].freeze
    private_constant :UNREADABLE, :CASTS

    # Raised by .build for a function this version of Flipper doesn't have,
    # like one added in a newer release. A NameError, so existing rescues of
    # NameError keep working.
    class UnknownFunction < NameError; end

    def self.build(object)
      return object if object.is_a?(self) || object.is_a?(Constant)

      case object
      when Hash
        name = object.keys.first
        args = object.values.first
        unless name
          raise ArgumentError, "#{object.inspect} cannot be converted into an expression"
        end

        # A single function argument can skip the array, like
        # { "Number" => { "Property" => "age" } }. Array() would split the
        # hash into key/value pairs, so wrap it instead.
        args = [args] if args.is_a?(Hash)

        new(name, Array(args).map { |o| build(o) })
      when String, Numeric, FalseClass, TrueClass
        Expression::Constant.new(object)
      when Symbol
        Expression::Constant.new(object.to_s)
      else
        raise ArgumentError, "#{object.inspect} cannot be converted into an expression"
      end
    end

    # Use #build
    private_class_method :new

    attr_reader :name, :function, :args

    def initialize(name, args = [])
      @name = name.to_s
      # Only constants defined directly on Expressions are functions. A plain
      # const_get would also find top-level ones like Integer or Object.
      function_name = @name.to_sym
      unless Expressions.constants(false).include?(function_name)
        raise UnknownFunction.new("uninitialized constant Flipper::Expressions::#{@name}", function_name)
      end
      @function = Expressions.const_get(function_name, false)
      @args = args
      @cast = CASTS.include?(@name)
    end

    def evaluate(context = {})
      value = evaluate_or_unreadable(context)
      UNREADABLE.equal?(value) ? nil : value
    end

    def eql?(other)
      other.is_a?(self.class) && @function == other.function && @args == other.args
    end
    alias_method :==, :eql?

    def hash
      [self.class, function, args].hash
    end

    # Public: Returns true if this expression contains an Any/All group with
    # no arguments anywhere in its tree. An empty All evaluates to true for
    # every actor and an empty Any to false for every actor, so persisting
    # one is almost always a mistake.
    def empty_groups?
      return true if group? && args.empty?

      args.any? { |arg| arg.is_a?(Expression) && arg.empty_groups? }
    end

    # Public: Returns a copy of this expression with empty Any/All groups
    # removed wherever removal cannot broaden the expression, or nil when no
    # conditions remain. An empty All can be removed from an All parent (it
    # contributes a constant true) and an empty Any from an Any parent (a
    # constant false), but an empty Any inside an All is kept because
    # removing it would broaden the expression from never-true.
    def prune_empty_groups
      prune_empty_groups_with_identity.expression
    end

    # Public: Returns true when this expression is guaranteed to match every
    # actor, e.g. an empty All group reaches an Any group or the root.
    def always_true?
      constant_group_value == true
    end

    def value
      {
        name => args.map(&:value)
      }
    end

    protected

    def evaluate_or_unreadable(context)
      values = args.map do |arg|
        arg.is_a?(Expression) ? arg.evaluate_or_unreadable(context) : arg.evaluate(context)
      end

      if values.any? { |value| UNREADABLE.equal?(value) }
        return UNREADABLE if @cast
        return false if function <= Expressions::Comparable

        values = values.map { |value| UNREADABLE.equal?(value) ? nil : value }
      end

      value = call_with_context? ? function.call(*values, context: context) : function.call(*values)
      @cast && value.nil? ? UNREADABLE : value
    end

    def prune_empty_groups_with_identity
      return PruneResult.new(expression: self) unless group?
      return PruneResult.new(constant_value: all?) if args.empty?

      pruned_args = args.map do |arg|
        if arg.is_a?(Expression)
          arg.prune_empty_groups_with_identity
        else
          PruneResult.new(expression: arg)
        end
      end

      kept = pruned_args.map do |result|
        if result.constant_value == false
          result.expression || build("Any" => []) if all?
        elsif result.constant_value.nil?
          result.expression
        end
      end.compact

      # No condition remains. Preserve this group's constant value for an
      # enclosing group, which lets an empty All disappear from All without
      # treating it as the unsafe empty-Any-in-All case.
      if kept.empty?
        return PruneResult.new(constant_value: constant_group_value)
      end

      pruned = build(name => kept)
      PruneResult.new(
        expression: pruned,
        constant_value: pruned.constant_group_value
      )
    end

    def constant_group_value
      return nil unless group?
      return all? if args.empty?

      values = args.map do |arg|
        arg.is_a?(Expression) ? arg.constant_group_value : nil
      end

      if all?
        return false if values.include?(false)
        return true if values.all?(true)
      else
        return true if values.include?(true)
        return false if values.all?(false)
      end

      nil
    end

    private

    def call_with_context?
      function.method(:call).parameters.any? do |type, name|
        name == :context && [:key, :keyreq].include?(type)
      end
    end
  end
end

Dir[File.join(File.dirname(__FILE__), 'expressions', '*.rb')].sort.each do |file|
  require "flipper/expressions/#{File.basename(file, '.rb')}"
end
