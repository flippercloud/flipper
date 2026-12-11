require "flipper/expression/cast"
require "flipper/sem_ver"

module Flipper
  module Expressions
    # Casts a value to a Flipper::SemVer so the comparison expressions order it
    # by semantic version precedence instead of as a string.
    #
    #   { "GreaterThanOrEqualTo" => [{ "SemVer" => [{ "Property" => ["app_version"] }] }, { "SemVer" => ["2.3.1"] }] }
    #
    # Returns nil for anything that isn't a version, like Time and Number, and
    # Expression#evaluate fails every comparison with it, Equal and NotEqual
    # included.
    class SemVer
      extend Expression::Cast

      def self.call(value)
        case value
        when Flipper::SemVer
          value
        when Integer, ::String
          Flipper::SemVer.parse(value.to_s)
        end
      end
    end
  end
end
