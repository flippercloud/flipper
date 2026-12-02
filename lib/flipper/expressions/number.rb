require "flipper/expression/cast"
require "flipper/typecast"

module Flipper
  module Expressions
    class Number
      extend Expression::Cast

      def self.call(value)
        Flipper::Typecast.to_number(value)
      rescue ArgumentError
        nil
      end
    end
  end
end
