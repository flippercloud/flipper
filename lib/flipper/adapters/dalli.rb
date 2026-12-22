require 'dalli'
require 'flipper'
require 'flipper/adapters/cache_base'

module Flipper
  module Adapters
    # Public: Adapter that wraps another adapter with the ability to cache
    # adapter calls in Memcached using the Dalli gem.
    class Dalli < CacheBase
      # Pass 0 to cache entries without a time limit.
      def initialize(adapter, cache, ttl = 3600, prefix: nil)
        super
      end

      # dalli < 2.7.7 doesn't define ValueOverMaxSize.
      VALUE_OVER_MAX_SIZE_ERRORS = defined?(::Dalli::ValueOverMaxSize) ? [::Dalli::ValueOverMaxSize] : []
      private_constant :VALUE_OVER_MAX_SIZE_ERRORS

      private

      def cache_fetch(key)
        value = nil
        fetched = false
        @cache.fetch(key, @ttl) do
          value = yield
          fetched = true
          value
        end
      rescue *VALUE_OVER_MAX_SIZE_ERRORS
        raise unless fetched
        value
      end

      def cache_read_multi(keys)
        @cache.get_multi(keys)
      end

      def cache_write(key, value)
        @cache.set(key, value, @ttl)
      rescue *VALUE_OVER_MAX_SIZE_ERRORS
        false
      end

      def cache_delete(key)
        @cache.delete(key)
      end
    end
  end
end
