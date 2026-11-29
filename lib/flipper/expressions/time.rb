require "time"

module Flipper
  module Expressions
    class Time
      # Returns the value as a UTC time, or nil when it can't be read as one, so
      # a missing or malformed property fails comparisons instead of the check.
      def self.call(value)
        case value
        when Numeric
          ::Time.at(value).utc
        when ::String
          ::Time.parse(value).utc
        when ::Time
          value.getutc
        when ::DateTime
          utc = value.new_offset(0)
          ::Time.utc(utc.year, utc.month, utc.day, utc.hour, utc.min, utc.sec + utc.sec_fraction)
        when ::Date
          ::Time.utc(value.year, value.month, value.day)
        end
      rescue ArgumentError, RangeError
        nil
      end
    end
  end
end
