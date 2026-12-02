require "time"
require "flipper/expression/cast"

module Flipper
  module Expressions
    class Time
      extend Expression::Cast

      # DateTime.new(1970, 1, 1).ajd: the Unix epoch as an astronomical Julian day.
      UNIX_EPOCH_AJD = Rational(4_881_175, 2)

      # Returns the value as a UTC time, or nil when it can't be read as one.
      def self.call(value)
        case value
        when Numeric
          ::Time.at(value).utc
        when ::String # a string with no offset is UTC, like a plain Date
          call(parse(value))
        when ::Time
          value.getutc
        when ::Date # and DateTime; a plain Date is midnight UTC
          ::Time.at((value.ajd - UNIX_EPOCH_AJD) * 86_400).utc
        end
      rescue ArgumentError, RangeError, TypeError
        nil
      end

      # Reads a string like DateTime.parse, but returns nil for a zone it can't
      # read, like "America/Chicago" or "+05:99", where DateTime.parse would
      # drop the zone and read the time as UTC.
      def self.parse(value)
        ::DateTime.parse(value, true, ::Date::GREGORIAN) if valid_zone?(value, ::Date._parse(value))
      end
      private_class_method :parse

      # A zone needs an offset under a day, and a numeric one needs whole hours
      # with minutes and seconds under 60. Checked here because date versions
      # disagree: 3.0 reads "+05:99" as 5h99m, while newer versions drop it.
      def self.valid_zone?(value, parts)
        zone = parts[:zone]
        # Ruby drops a bracketed zone, like "2026-11-01T09:30:00[America/Chicago]"
        return !value.include?("[") if zone.nil?

        offset = parts[:offset]
        return false if offset.nil? || offset.abs >= 86_400
        return true unless zone.match?(/[+-]\d/) # a named zone, like EST or Z

        match = zone.match(/[+-]\d{1,2}(?::?(\d{2}))?(?::?(\d{2}))?\z/)
        !match.nil? && match[1].to_i < 60 && match[2].to_i < 60
      end
      private_class_method :valid_zone?
    end
  end
end
