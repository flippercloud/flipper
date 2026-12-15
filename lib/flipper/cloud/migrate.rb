require "flipper/adapters/http/client"
require "flipper/cloud/url_validator"
require "flipper/typecast"

module Flipper
  module Cloud
    MigrateResult = Struct.new(:code, :url, :message, keyword_init: true) do
      def failure_message(action)
        text = "#{action} failed"
        text += " (HTTP #{code})" if code
        text += ": #{message}" if message
        text
      end
    end

    NETWORK_ERRORS = [
      SocketError,
      SystemCallError,
      IOError,
      Timeout::Error,
      OpenSSL::SSL::SSLError,
    ].freeze
    private_constant :NETWORK_ERRORS

    DEFAULT_CLOUD_URL = "https://www.flippercloud.io".freeze

    # Public: Migrate features to Flipper Cloud.
    #
    # flipper  - The Flipper instance to export features from (default: Flipper).
    # app_name - Optional String name of the application.
    #
    # Returns a MigrateResult with code, url, and message.
    def self.migrate(flipper = Flipper, app_name: nil)
      export = flipper.export(format: :json, version: 1)
      payload = {
        export: Typecast.from_json(export.contents),
        metadata: {app_name: app_name},
      }

      client = build_client("/api")
      begin
        response = client.post("/migrate", Typecast.to_gzip(Typecast.to_json(payload)))
      rescue *NETWORK_ERRORS => error
        return unreachable_result(error)
      end
      body = Typecast.from_json(response.body) rescue nil

      MigrateResult.new(
        code: response.code.to_i,
        url: body&.dig("url"),
        message: body&.dig("error"),
      )
    end

    # Public: Push features to an existing Flipper Cloud project.
    #
    # token   - The String token for the Cloud environment.
    # flipper - The Flipper instance to export features from (default: Flipper).
    #
    # Returns a MigrateResult with code and message.
    def self.push(token, flipper = Flipper)
      export = flipper.export(format: :json, version: 1)

      client = build_client("/adapter", headers: {
        "flipper-cloud-token" => token,
      })
      begin
        response = client.post("/import", Typecast.to_gzip(export.contents))
      rescue *NETWORK_ERRORS => error
        return unreachable_result(error)
      end
      body = Typecast.from_json(response.body) rescue nil

      MigrateResult.new(
        code: response.code.to_i,
        url: nil,
        message: body&.dig("error"),
      )
    end

    def self.unreachable_result(error)
      MigrateResult.new(message: "Could not reach Flipper Cloud (#{error.message})")
    end
    private_class_method :unreachable_result

    # Private: Build an HTTP client for Cloud API requests.
    def self.build_client(path, headers: {})
      base_url = UrlValidator.validate(ENV.fetch("FLIPPER_CLOUD_URL", DEFAULT_CLOUD_URL))

      Flipper::Adapters::Http::Client.new(
        url: "#{base_url}#{path}",
        headers: {"content-encoding" => "gzip"}.merge(headers),
        open_timeout: 5,
        read_timeout: 30,
        write_timeout: 30,
        max_retries: 2,
      )
    end
    private_class_method :build_client

  end
end
