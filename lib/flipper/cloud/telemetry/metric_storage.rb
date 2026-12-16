module Flipper
  module Cloud
    class Telemetry
      class MetricStorage
        def initialize
          @mutex = Mutex.new
          @storage = {}
        end

        def increment(metric)
          @mutex.synchronize { @storage[metric] = @storage.fetch(metric, 0) + 1 }
        end

        def drain
          metrics = @mutex.synchronize do
            drained = @storage
            @storage = {}
            drained
          end
          metrics.freeze
        end

        def empty?
          @mutex.synchronize { @storage.empty? }
        end
      end
    end
  end
end
