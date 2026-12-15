require 'flipper/ui/action'
require 'flipper/ui/util'
require 'flipper/cloud/migrate'

module Flipper
  module UI
    module Actions
      class CloudMigrate < UI::Action
        route %r{\A/settings\/cloud/?\Z}

        def post
          unless Flipper::UI.configuration.cloud_recommendation
            status 404
            halt [@code, @headers, ['Not Found']]
          end

          render_read_only if read_only?

          result = Flipper::Cloud.migrate(flipper)

          if result.url
            status 302
            header 'location', result.url
            halt [@code, @headers, ['']]
          else
            message = "Migration failed (HTTP #{result.code})"
            message << ": #{result.message}" if result.message
            redirect_to "/settings?error=#{Flipper::UI::Util.escape(message)}"
          end
        end
      end
    end
  end
end
