# frozen_string_literal: true

module Feral
  # A deliberately small source generator, not a C++ parser or runtime.
  module SML
    def self.machine(name, &block)
      Machine.new(name).tap { |machine| machine.instance_eval(&block) }.to_source
    end

    class Machine
      IDENTIFIER = /\A[A-Za-z][A-Za-z0-9_]*\z/

      def initialize(name)
        @name = identifier(name)
        @states = {}
        @events = {}
        @actions = {}
        @transitions = []
      end

      def state(name, initial: false)
        register(@states, name, initial)
      end

      def event(name, fields: {})
        raise ArgumentError, "event fields must be a Hash" unless fields.is_a?(Hash)
        declarations = fields.map do |field, type|
          "#{fragment(type)} #{identifier(field)};"
        end
        register(@events, name, declarations)
      end

      def action(name, body:, parameters: "")
        raise ArgumentError, "action body must be a String" unless body.is_a?(String) && !body.strip.empty?
        raise ArgumentError, "parameters must be a String" unless parameters.is_a?(String)
        register(@actions, name, [parameters.dup, body.dup])
      end

      def transition(source, event, to:, action: nil)
        @transitions << [identifier(source), identifier(event), identifier(to), action && identifier(action)]
      end

      def to_source
        validate!
        lines = ["#pragma once", "#include <boost/sml.hpp>", "", "namespace #{@name}_fsm {", "namespace sml = boost::sml;", ""]
        @states.each_key { |state| lines << "struct state_#{state} {};" }
        @events.each do |event, fields|
          lines << "struct event_#{event} {"
          fields.each { |field| lines << "    #{field}" }
          lines << "};"
        end
        lines << ""
        @actions.each do |action, (parameters, body)|
          lines << "struct action_#{action} {"
          lines << "    void operator()(#{parameters}) const {"
          body.each_line { |line| lines << "        #{line.chomp}" }
          lines << "    }"
          lines << "};"
        end
        lines.concat(["", "struct #{@name} {", "    auto operator()() const {", "        using namespace sml;", "        return make_transition_table("])
        rows = @transitions.map do |source, event, destination, action|
          initial = @states.fetch(source) ? "*" : ""
          effect = action ? " / action_#{action}{}" : ""
          "            #{initial}state<state_#{source}> + event<event_#{event}>#{effect} = state<state_#{destination}>"
        end
        lines << rows.join(",\n")
        lines.concat(["        );", "    }", "};", "} // namespace #{@name}_fsm", ""])
        lines.join("\n")
      end

      private

      def identifier(value)
        name = value.to_s
        raise ArgumentError, "invalid C++ identifier: #{name.inspect}" unless IDENTIFIER.match?(name)
        name
      end

      def fragment(value)
        raise ArgumentError, "invalid C++ type" unless value.is_a?(String) && !value.strip.empty? && !value.match?(/[\r\n;{}]/)
        value
      end

      def register(collection, name, value)
        key = identifier(name)
        raise ArgumentError, "duplicate declaration: #{key}" if collection.key?(key)
        collection[key] = value
        self
      end

      def validate!
        raise ArgumentError, "exactly one initial state required" unless @states.values.count(true) == 1
        raise ArgumentError, "at least one transition required" if @transitions.empty?
        seen = {}
        @transitions.each do |source, event, destination, action|
          raise ArgumentError, "unknown state" unless @states.key?(source) && @states.key?(destination)
          raise ArgumentError, "unknown event: #{event}" unless @events.key?(event)
          raise ArgumentError, "unknown action: #{action}" if action && !@actions.key?(action)
          key = [source, event]
          raise ArgumentError, "ambiguous transition: #{key.join('/')}" if seen[key]
          seen[key] = true
        end
        initial = @states.key(true)
        raise ArgumentError, "initial state has no outgoing transition" unless @transitions.any? { |row| row.first == initial }
      end
    end
  end
end
