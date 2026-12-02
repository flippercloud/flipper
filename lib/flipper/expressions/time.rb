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
          datetime = parse(value)
          call(datetime) if datetime
        when ::Time
          value.getutc
        when ::Date # and DateTime; a plain Date is midnight UTC
          ::Time.at((value.ajd - UNIX_EPOCH_AJD) * 86_400).utc
        end
      rescue ArgumentError, RangeError, TypeError
        nil
      end

      # Reads a string like DateTime.parse does, but returns nil for a zone it
      # can't read, like "America/Chicago" or "+05:99", instead of dropping the
      # zone. Builds from the parsed parts so the string is only parsed once.
      def self.parse(value)
        parts = ::Date._parse(value)
        return unless valid_zone?(parts)

        year, month, day = parts.values_at(:year, :mon, :mday)
        if year && month && day
          second = parts[:sec] || 0
          second = 59 if second == 60 # a leap second, which DateTime.parse reads as :59
          seconds = second + (parts[:sec_fraction] || 0)
          offset = Rational(parts[:offset] || 0, 86_400)
          ::DateTime.new(year, month, day, parts[:hour] || 0, parts[:min] || 0, seconds, offset, ::Date::GREGORIAN)
        else # a partial date, like "Nov 1 09:30", which DateTime.parse fills in
          ::DateTime.parse(value, true, ::Date::GREGORIAN)
        end
      end
      private_class_method :parse

      # A zone needs an offset under a day, with minutes and seconds under 60.
      # Checked here because date versions disagree: 3.0 reads "+05:99" as
      # 5h99m and newer versions drop it, which DateTime.parse reads as UTC.
      def self.valid_zone?(parts)
        zone = parts[:zone]
        return true if zone.nil?

        offset = parts[:offset]
        return false unless offset && offset.abs < 86_400

        _, minutes, seconds = zone.match(/[+-]\d{1,2}:?(\d{2})?(?::?(\d{2}))?\z/).to_a
        minutes.to_i < 60 && seconds.to_i < 60
      end
      private_class_method :valid_zone?
    end
  end
end
