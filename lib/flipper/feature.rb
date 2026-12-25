require 'flipper/errors'
require 'flipper/type'
require 'flipper/gate'
require 'flipper/feature_check_context'
require 'flipper/gate_values'

module Flipper
  class Feature
    # Private: The name of feature instrumentation events.
    InstrumentationName = "feature_operation.#{InstrumentationNamespace}".freeze

    # Private: Gates hold no state, so every feature shares the same instances
    # instead of allocating six per feature (adapters build throwaway features
    # on every get_all).
    GATES_HASH = {
      boolean: Gates::Boolean.new,
      expression: Gates::Expression.new,
      actor: Gates::Actor.new,
      percentage_of_actors: Gates::PercentageOfActors.new,
      percentage_of_time: Gates::PercentageOfTime.new,
      group: Gates::Group.new,
    }.freeze
    private_constant :GATES_HASH

    GATES = GATES_HASH.values.freeze
    private_constant :GATES

    NON_BOOLEAN_GATES = (GATES - [GATES_HASH[:boolean]]).freeze
    private_constant :NON_BOOLEAN_GATES

    FAST_PATH_FALLBACK = :__flipper_fallback__
    private_constant :FAST_PATH_FALLBACK

    # Public: The name of the feature.
    attr_reader :name

    # Public: Name converted to value safe for adapter.
    attr_reader :key

    # Private: The adapter this feature should use.
    attr_reader :adapter

    # Private: What is being used to instrument all the things.
    attr_reader :instrumenter

    # Internal: Resolves group names for the instance that owns this feature.
    attr_reader :group_resolver

    # Internal: Resolves features referenced by expressions.
    attr_reader :feature_resolver

    # Internal: Identity used to isolate circular expression tracking.
    attr_reader :instance_key

    # Internal: Initializes a new feature instance.
    #
    # name - The Symbol or String name of the feature.
    # adapter - The adapter that will be used to store details about this feature.
    #
    # options - The Hash of options.
    #           :instrumenter - What to use to instrument all the things.
    #
    def initialize(name, adapter, options = {})
      @name = name
      @key = name.to_s
      @instrumenter = options.fetch(:instrumenter, Instrumenters::Noop)
      @adapter = adapter
      @group_resolver = options.fetch(:group_resolver, Flipper)
      @feature_resolver = options.fetch(:feature_resolver, Flipper)
      @instance_key = options[:instance_key]
    end

    # Public: Enable this feature for something.
    #
    # Returns the result of Adapter#enable.
    def enable(thing = true)
      enable_thing(thing, validate_expression: true)
    end

    # Public: Disable this feature for something.
    #
    # Returns the result of Adapter#disable.
    def disable(thing = false)
      ensure_not_reserved!
      instrument(:disable) do |payload|
        gate = gate_for(thing)
        wrapped_thing = wrap_for(gate, thing)

        adapter.add self

        payload[:gate_name] = gate.name
        payload[:thing] = wrapped_thing

        adapter.disable self, gate, wrapped_thing
      end
    end

    # Public: Adds this feature. Adding on purpose is allowed in strict mode;
    # enable and disable still raise there for a feature that doesn't exist.
    #
    # Returns the result of Adapter#add.
    def add
      ensure_not_reserved!
      instrument(:add) do
        Adapters::Strict.adding(key) { adapter.add(self) }
      end
    end

    # Public: Does this feature exist in the adapter.
    #
    # Returns true if exists in adapter else false.
    def exist?
      instrument(:exist?) { adapter.features.include?(key) }
    end

    # Public: Removes this feature.
    #
    # Returns the result of Adapter#remove.
    def remove
      instrument(:remove) { adapter.remove(self) }
    end

    # Public: Clears all gate values for this feature.
    #
    # Returns the result of Adapter#clear.
    def clear
      ensure_not_reserved!
      instrument(:clear) { adapter.clear(self) }
    end

    # Public: Check if a feature is enabled for zero or more actors.
    #
    # Returns true if enabled, false if not.
    def enabled?(*actors)
      unless instrumenting?
        return enabled_without_instrumentation?(actors)
      end

      actors = wrap_actors(actors)

      # thing is left for backwards compatibility
      instrument(:enabled?, thing: actors&.first, actors: actors) do |payload|
        raw = adapter.get(self)
        fast_gate = open_gate_name_from_raw(raw, actors)

        if fast_gate.equal?(FAST_PATH_FALLBACK)
          context = FeatureCheckContext.new(
            feature_name: @name,
            values: GateValues.new(raw),
            actors: actors,
            feature: self
          )

          if open_gate = gates.detect { |gate| gate.open?(context) }
            payload[:gate_name] = open_gate.name
            true
          else
            false
          end
        elsif fast_gate
          payload[:gate_name] = fast_gate
          true
        else
          false
        end
      end
    end

    # Public: Enables an expression_to_add for a feature.
    #
    # expression - an Expression or Hash that can be converted to an expression.
    #
    # Returns result of enable.
    # Raises ArgumentError if the expression contains empty Any/All groups,
    # because an empty All matches every actor.
    def enable_expression(expression)
      enable Expression.build(expression)
    end

    # Public: Add an expression for a feature.
    #
    # expression_to_add - an expression or Hash that can be converted to an expression.
    #
    # Returns result of enable.
    # Raises ArgumentError if the resulting expression contains empty Any/All
    # groups, because an empty All matches every actor.
    def add_expression(expression_to_add)
      expression_to_add = Expression.build(expression_to_add)

      new_expression = if (current_expression = expression)
        current_expression.add(expression_to_add)
      else
        expression_to_add
      end

      enable new_expression
    end

    # Public: Enables a feature for an actor.
    #
    # actor - a Flipper::Types::Actor instance or an object that responds
    #         to flipper_id.
    #
    # Returns result of enable.
    def enable_actor(actor)
      enable Types::Actor.wrap(actor)
    end

    # Public: Enables a feature for a group.
    #
    # group - a Flipper::Types::Group instance or a String or Symbol name of a
    #         registered group.
    #
    # Returns result of enable.
    def enable_group(group)
      enable Types::Group.wrap(group, @group_resolver)
    end

    # Public: Enables a feature a percentage of time.
    #
    # percentage - a Flipper::Types::PercentageOfTime instance or an object that
    #              responds to to_i.
    #
    # Returns result of enable.
    def enable_percentage_of_time(percentage)
      enable Types::PercentageOfTime.wrap(percentage)
    end

    # Public: Enables a feature for a percentage of actors.
    #
    # percentage - a Flipper::Types::PercentageOfTime instance or an object that
    #              responds to to_i.
    #
    # Returns result of enable.
    def enable_percentage_of_actors(percentage)
      enable Types::PercentageOfActors.wrap(percentage)
    end

    # Public: Disables an expression for a feature.
    #
    # expression - an expression or Hash that can be converted to an expression.
    #
    # Returns result of disable.
    def disable_expression
      disable Flipper.all # just need an expression to clear
    end

    # Public: Remove an expression from a feature. Does nothing if no expression is
    # currently enabled. Removing the last condition disables the expression
    # rather than persisting an empty group.
    #
    # expression - an Expression or Hash that can be converted to an expression.
    #
    # Returns result of enable or disable or nil (if no expression enabled).
    def remove_expression(expression_to_remove)
      if (current_expression = expression)
        remaining = current_expression
          .remove(Expression.build(expression_to_remove))
          .prune_empty_groups

        if remaining.nil?
          disable_expression
        else
          # remove and prune only delete nodes, so any empty group left in
          # remaining was already stored (e.g. mirrored by sync). Persist it
          # unvalidated: rejecting it here would block removing unrelated
          # conditions from legacy data.
          enable_thing(remaining, validate_expression: false)
        end
      end
    end

    # Public: Disables a feature for an actor.
    #
    # actor - a Flipper::Types::Actor instance or an object that responds
    #         to flipper_id.
    #
    # Returns result of disable.
    def disable_actor(actor)
      disable Types::Actor.wrap(actor)
    end

    # Public: Disables a feature for a group.
    #
    # group - a Flipper::Types::Group instance or a String or Symbol name of a
    #         registered group.
    #
    # Returns result of disable.
    def disable_group(group)
      disable Types::Group.wrap(group, @group_resolver)
    end

    # Public: Disables a feature a percentage of time.
    #
    # percentage - a Flipper::Types::PercentageOfTime instance or an object that
    #              responds to to_i.
    #
    # Returns result of disable.
    def disable_percentage_of_time
      disable Types::PercentageOfTime.new(0)
    end

    # Public: Disables a feature for a percentage of actors.
    #
    # percentage - a Flipper::Types::PercentageOfTime instance or an object that
    #              responds to to_i.
    #
    # Returns result of disable.
    def disable_percentage_of_actors
      disable Types::PercentageOfActors.new(0)
    end

    # Public: Returns state for feature (:on, :off, or :conditional).
    def state
      values = gate_values

      if values.boolean || values.percentage_of_time == 100
        :on
      elsif NON_BOOLEAN_GATES.detect { |gate| gate.enabled?(values.send(gate.key)) }
        :conditional
      else
        :off
      end
    end

    # Public: Is the feature fully enabled.
    def on?
      state == :on
    end

    # Public: Is the feature fully disabled.
    def off?
      state == :off
    end

    # Public: Is the feature conditionally enabled for a given actor, group,
    # percentage of actors or percentage of the time.
    def conditional?
      state == :conditional
    end

    # Public: Returns the raw gate values stored by the adapter.
    def gate_values
      adapter_values = adapter.get(self)
      GateValues.new(adapter_values)
    end

    # Public: Get groups enabled for this feature.
    #
    # Returns Set of Flipper::Types::Group instances.
    def enabled_groups
      groups_value.map { |name| @group_resolver.group(name) }.to_set
    end
    alias_method :groups, :enabled_groups

    # Public: Get groups not enabled for this feature.
    #
    # Returns Set of Flipper::Types::Group instances.
    def disabled_groups
      @group_resolver.groups - enabled_groups
    end

    def expression
      Flipper::Expression.build(expression_value) if expression_value
    end

    # Public: Get the adapter value for the groups gate.
    #
    # Returns Set of String group names.
    def groups_value
      gate_values.groups
    end

    # Public: Get the adapter value for the expression gate.
    #
    # Returns expression.
    def expression_value
      gate_values.expression
    end

    # Public: Get the adapter value for the actors gate.
    #
    # Returns Set of String flipper_id's.
    def actors_value
      gate_values.actors
    end

    # Public: Get the adapter value for the boolean gate.
    #
    # Returns true or false.
    def boolean_value
      gate_values.boolean
    end

    # Public: Get the adapter value for the percentage of actors gate.
    #
    # Returns Integer greater than or equal to 0 and less than or equal to 100.
    def percentage_of_actors_value
      gate_values.percentage_of_actors
    end

    # Public: Get the adapter value for the percentage of time gate.
    #
    # Returns Integer greater than or equal to 0 and less than or equal to 100.
    def percentage_of_time_value
      gate_values.percentage_of_time
    end

    # Public: Get the gates that have been enabled for the feature.
    #
    # Returns an Array of Flipper::Gate instances.
    def enabled_gates
      values = gate_values
      gates.select { |gate| gate.enabled?(values.send(gate.key)) }
    end

    # Public: Get the names of the enabled gates.
    #
    # Returns an Array of gate names.
    def enabled_gate_names
      enabled_gates.map(&:name)
    end

    # Public: Get the gates that have not been enabled for the feature.
    #
    # Returns an Array of Flipper::Gate instances.
    def disabled_gates
      gates - enabled_gates
    end

    # Public: Get the names of the disabled gates.
    #
    # Returns an Array of gate names.
    def disabled_gate_names
      disabled_gates.map(&:name)
    end

    # Public: Returns the string representation of the feature.
    def to_s
      name.to_s
    end

    # Public: Identifier to be used in the url (a rails-ism).
    def to_param
      to_s
    end

    # Public: Pretty string version for debugging.
    def inspect
      attributes = [
        "name=#{name.inspect}",
        "state=#{state.inspect}",
        "enabled_gate_names=#{enabled_gate_names.inspect}",
        "adapter=#{adapter.name.inspect}",
      ]
      "#<#{self.class.name}:#{object_id} #{attributes.join(', ')}>"
    end

    # Public: Get all the gates used to determine enabled/disabled for the feature.
    #
    # Returns an array of gates
    def gates
      GATES
    end

    def gates_hash
      GATES_HASH
    end

    # Public: Find a gate by name.
    #
    # Returns a Flipper::Gate if found, nil if not.
    def gate(name)
      gates_hash[name.to_sym]
    end

    # Public: Find the gate that protects an actor.
    #
    # actor - The object for which you would like to find a gate
    #
    # Returns a Flipper::Gate.
    # Raises Flipper::GateNotFound if no gate found for actor
    def gate_for(actor)
      gates.detect { |gate| gate.protects?(actor) } || raise(GateNotFound, actor)
    end

    private

    # Private: Groups resolve through the instance that owns this feature, so
    # a named instance's groups are found in its own registry.
    def wrap_for(gate, thing)
      gate.name == :group ? Types::Group.wrap(thing, @group_resolver) : gate.wrap(thing)
    end

    # Internal: Mirrors a trusted remote expression during adapter sync,
    # including legacy expressions that predate empty-group validation.
    #
    # Returns the result of Adapter#enable.
    def enable_expression_from_sync(expression)
      enable_thing(Expression.build(expression), validate_expression: false)
    end

    def enable_thing(thing, validate_expression:)
      ensure_not_reserved!
      instrument(:enable) do |payload|
        gate = gate_for(thing)
        wrapped_thing = wrap_for(gate, thing)
        validate_expression!(wrapped_thing) if validate_expression

        adapter.add self

        payload[:gate_name] = gate.name
        payload[:thing] = wrapped_thing

        adapter.enable self, gate, wrapped_thing
      end
    end

    # Private: Raises if an expression about to be enabled contains empty
    # Any/All groups. An empty All evaluates to true for every actor, so
    # persisting one silently enables the feature for everyone.
    #
    # Returns the expression.
    def validate_expression!(expression)
      if expression.is_a?(Expression) && expression.empty_groups?
        raise ArgumentError, "#{expression.value.inspect} contains empty Any/All groups and cannot be enabled (an empty All matches every actor, an empty Any matches none). Remove the empty groups or add conditions to them."
      end

      expression
    end

    # Private: Wrap the actors passed to enabled? in a single pass to avoid
    # intermediate array allocations on the hot path. Arrays are flattened one
    # level; the explicit is_a?(Array) check (instead of flatten) avoids the
    # to_ary warning that happens when passing a DelegateClass of an
    # ActiveRecord object. This is tested in
    # spec/flipper/model/active_record_spec.rb. Nils are dropped to allow the
    # null object pattern. See https://github.com/flippercloud/flipper/pull/887
    #
    # Returns an Array of Types::Actor instances or nil if no actors.
    def wrap_actors(actors)
      return nil if actors.empty?

      wrapped = []
      actors.each do |actor|
        if actor.is_a?(Array)
          actor.each do |nested_actor|
            wrapped << Types::Actor.wrap(nested_actor) unless nested_actor.nil?
          end
        elsif !actor.nil?
          wrapped << Types::Actor.wrap(actor)
        end
      end
      wrapped.empty? ? nil : wrapped
    end

    # Private: Raises for names reserved for Flipper's own data.
    def ensure_not_reserved!
      raise ReservedKeyError.new(key) if Flipper.reserved_key?(key)
    end

    # Private: Instrument a feature operation.
    def instrument(operation, initial_payload = {})
      @instrumenter.instrument(InstrumentationName, initial_payload) do |payload|
        payload[:feature] = self
        payload[:feature_name] = name
        # Named instances say which instance the event came from; the
        # default instance's payload is unchanged.
        payload[:instance] = @instance_key if @instance_key
        payload[:operation] = operation
        payload[:result] = yield(payload) if block_given?
      end
    end

    def instrumenting?
      if @instrumenter.equal?(Instrumenters::Noop)
        false
      elsif defined?(ActiveSupport::Notifications) && @instrumenter.equal?(ActiveSupport::Notifications)
        ActiveSupport::Notifications.notifier.listening?(InstrumentationName)
      else
        true
      end
    end

    def enabled_without_instrumentation?(actors)
      if actors.empty?
        raw = adapter.get(self)
        fast_gate = open_gate_name_from_raw_single(raw, nil)
        return !!fast_gate unless fast_gate.equal?(FAST_PATH_FALLBACK)

        wrapped_actors = nil
      elsif actors.size == 1 && !actors[0].is_a?(Array)
        actor = actors[0]
        if actor.nil?
          actor_id = nil
        elsif actor.is_a?(Types::Actor)
          actor_id = actor.value
        elsif actor.respond_to?(:flipper_id)
          actor_id = actor.flipper_id.to_s
        else
          raise ArgumentError, "#{actor.inspect} must respond to flipper_id, but does not"
        end

        raw = adapter.get(self)
        fast_gate = open_gate_name_from_raw_single(raw, actor_id)
        return !!fast_gate unless fast_gate.equal?(FAST_PATH_FALLBACK)

        wrapped_actors = actor.nil? ? nil : [Types::Actor.wrap(actor)]
      else
        wrapped_actors = wrap_actors(actors)
        raw = adapter.get(self)
        fast_gate = open_gate_name_from_raw(raw, wrapped_actors)
        return !!fast_gate unless fast_gate.equal?(FAST_PATH_FALLBACK)
      end

      context = FeatureCheckContext.new(
        feature_name: @name,
        values: GateValues.new(raw),
        actors: wrapped_actors,
        feature: self
      )
      gates.any? { |gate| gate.open?(context) }
    end

    def open_gate_name_from_raw_single(raw, actor_id)
      return :boolean if Typecast.to_boolean(raw[:boolean])

      expr = raw[:expression]
      return FAST_PATH_FALLBACK if !expr.nil? && !expr.empty?

      if actor_id
        enabled_actors = raw[:actors]
        if enabled_actors.is_a?(Set)
          return :actor if enabled_actors.include?(actor_id)
        elsif !enabled_actors.nil? && !enabled_actors.empty?
          return FAST_PATH_FALLBACK
        end

        poa = raw[:percentage_of_actors]
        return FAST_PATH_FALLBACK if !(poa.nil? || poa == 0 || poa == '0')
      end

      pot = raw[:percentage_of_time]
      return FAST_PATH_FALLBACK if !(pot.nil? || pot == 0 || pot == '0')

      if actor_id
        groups = raw[:groups]
        return FAST_PATH_FALLBACK if !groups.nil? && !groups.empty?
      end

      nil
    end

    def open_gate_name_from_raw(raw, actors)
      return :boolean if Typecast.to_boolean(raw[:boolean])

      expr = raw[:expression]
      return FAST_PATH_FALLBACK if !expr.nil? && !expr.empty?

      has_actors = actors && !actors.empty?
      if has_actors
        enabled_actors = raw[:actors]
        if enabled_actors.is_a?(Set)
          return :actor if actors.any? { |actor| enabled_actors.include?(actor.value) }
        elsif !enabled_actors.nil? && !enabled_actors.empty?
          return FAST_PATH_FALLBACK
        end

        poa = raw[:percentage_of_actors]
        return FAST_PATH_FALLBACK if !(poa.nil? || poa == 0 || poa == '0')
      end

      pot = raw[:percentage_of_time]
      return FAST_PATH_FALLBACK if !(pot.nil? || pot == 0 || pot == '0')

      if has_actors
        groups = raw[:groups]
        return FAST_PATH_FALLBACK if !groups.nil? && !groups.empty?
      end

      nil
    end
  end
end
