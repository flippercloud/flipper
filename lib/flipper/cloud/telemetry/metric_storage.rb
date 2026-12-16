require 'concurrent/map'

module Flipper
  module Cloud
    class Telemetry
      class MetricStorage
        def initialize
          @storage = Concurrent::Map.new
        end

        def increment(metric)
          @storage.compute(metric) { |count| (count || 0) + 1 }
        end

        def drain
          metrics = {}
          @storage.keys.each do |metric|
            count = @storage.delete(metric)
            metrics[metric] = count if count
          end
          metrics.freeze
        end

        def empty?
          @storage.empty?
        end
      end
    end
  end
end
