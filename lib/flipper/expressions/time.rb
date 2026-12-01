require "time"

module Flipper
  module Expressions
    class Time
      # DateTime.new(1970, 1, 1).ajd: the Unix epoch as an astronomical Julian day.
      UNIX_EPOCH_AJD = Rational(4_881_175, 2)

      # Returns the value as a UTC time, or nil when it can't be read as one, so
      # a missing or malformed property fails comparisons instead of the check.
      def self.call(value)
        case value
        when Numeric
          ::Time.at(value).utc
        when ::String # a string with no offset is UTC, like a plain Date
          parts = ::Date._parse(value)
          return if parts[:zone] && parts[:offset].nil? # a zone name it can't read
          call(::DateTime.parse(value, true, ::Date::GREGORIAN))
        when ::Time
          value.getutc
        when ::Date # and DateTime; a plain Date is midnight UTC
          ::Time.at((value.ajd - UNIX_EPOCH_AJD) * 86_400).utc
        end
      rescue ArgumentError, RangeError
        nil
      end
    end
  end
end
