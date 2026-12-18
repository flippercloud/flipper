require 'flipper/cloud/telemetry/metric_storage'
require 'flipper/cloud/telemetry/metric'

RSpec.describe Flipper::Cloud::Telemetry::MetricStorage do
  describe "#increment" do
    it "increments the counter for the metric" do
      metric_storage = described_class.new
      metric = Flipper::Cloud::Telemetry::Metric.new(:search, true, 1696793160)
      other = Flipper::Cloud::Telemetry::Metric.new(:search, false, 1696793160)

      metric_storage.increment(metric)
      5.times { metric_storage.increment(metric) }
      metric_storage.increment(other)

      expect(metric_storage.drain).to eq(metric => 6, other => 1)
    end

    it "counts every increment while another thread drains" do
      yielding_metric = Class.new(Flipper::Cloud::Telemetry::Metric) do
        def hash
          Thread.pass
          super
        end
      end
      metrics = [
        yielding_metric.new(:search, true, 1696793160),
        yielding_metric.new(:search, false, 1696793160),
      ]
      metric_storage = described_class.new
      totals = Hash.new(0)
      done = false

      drainer = Thread.new do
        until done
          metric_storage.drain.each { |metric, count| totals[metric] += count }
        end
      end
      begin
        workers = Array.new(4) do
          Thread.new { 500.times { |i| metric_storage.increment(metrics[i % 2]) } }
        end
        workers.each(&:join)
      ensure
        done = true
        drainer.join
      end
      metric_storage.drain.each { |metric, count| totals[metric] += count }

      expect(totals).to eq(metrics[0] => 1000, metrics[1] => 1000)
    end
  end

  describe "#drain" do
    it "returns clears metrics and return hash" do
      metric_storage = described_class.new
      counts = {
        Flipper::Cloud::Telemetry::Metric.new(:search, true, 1696793160) => 10,
        Flipper::Cloud::Telemetry::Metric.new(:search, false, 1696793161) => 15,
        Flipper::Cloud::Telemetry::Metric.new(:plausible, true, 1696793162) => 25,
        Flipper::Cloud::Telemetry::Metric.new(:administrator, true, 1696793164) => 1,
        Flipper::Cloud::Telemetry::Metric.new(:administrator, false, 1696793164) => 24,
      }
      counts.each do |metric, count|
        count.times { metric_storage.increment(metric) }
      end

      drained = metric_storage.drain
      expect(drained).to be_frozen
      expect(drained).to eq(counts)
      expect(metric_storage).to be_empty
    end
  end

  describe "#empty?" do
    it "returns true if empty" do
      metric_storage = described_class.new
      expect(metric_storage).to be_empty
    end

    it "returns false if not empty" do
      metric_storage = described_class.new
      metric_storage.increment Flipper::Cloud::Telemetry::Metric.new(:search, true, 1696793160)
      expect(metric_storage).not_to be_empty
    end
  end
end
