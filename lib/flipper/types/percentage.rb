require 'flipper/typecast'

module Flipper
  module Types
    class Percentage < Type
      def initialize(value)
        value = Typecast.to_number(value)

        unless value >= 0 && value <= 100
          raise ArgumentError,
                "value must be a positive number less than or equal to 100, but was #{value}"
        end

        # Adapters store percentages as strings. A Rational's "1/2" is read
        # back as 1, so store a decimal like other fractional percentages.
        @value = value.is_a?(Rational) ? value.to_f : value
      end
    end
  end
end
