require "flipper/cloud/migrate"
require "flipper/typecast"
require "webmock/rspec"

RSpec.describe Flipper::Cloud, ".migrate" do
  let(:flipper) { Flipper.new(Flipper::Adapters::Memory.new) }

  before do
    flipper.enable :search
    flipper.disable :analytics
    flipper.enable_percentage_of_actors :checkout, 50
  end

  around do |example|
    original = ENV["FLIPPER_CLOUD_URL"]
    ENV["FLIPPER_CLOUD_URL"] = "https://localhost:5555"
    example.run
  ensure
    ENV["FLIPPER_CLOUD_URL"] = original
  end

  def decompress_request_body
    raw = WebMock::RequestRegistry.instance.requested_signatures.hash.keys.last.body
    JSON.parse(Flipper::Typecast.from_gzip(raw))
  end

  describe ".migrate" do
    it "returns a MigrateResult with code and url on success" do
      stub_request(:post, "https://localhost:5555/api/migrate")
        .to_return(body: '{"url":"https://localhost:5555/cloud/setup/abc123"}', headers: {"Content-Type" => "application/json"})

      result = Flipper::Cloud.migrate(flipper)

      expect(result).to be_a(Flipper::Cloud::MigrateResult)
      expect(result.code).to eq(200)
      expect(result.url).to eq("https://localhost:5555/cloud/setup/abc123")
    end

    it "sends export data and metadata in the request body" do
      stub = stub_request(:post, "https://localhost:5555/api/migrate")
        .to_return(body: '{"url":"https://localhost:5555/cloud/setup/abc123"}')

      Flipper::Cloud.migrate(flipper, app_name: "MyApp")

      expect(stub).to have_been_requested
      body = decompress_request_body
      expect(body["metadata"]["app_name"]).to eq("MyApp")
      expect(body["export"]["version"]).to eq(1)
      expect(body["export"]["features"]).to have_key("search")
    end

    it "sends gzip-compressed request body" do
      stub = stub_request(:post, "https://localhost:5555/api/migrate")
        .with(headers: {"content-encoding" => "gzip"})
        .to_return(body: '{"url":"https://localhost:5555/cloud/setup/abc"}')

      Flipper::Cloud.migrate(flipper)

      expect(stub).to have_been_requested
      body = decompress_request_body
      expect(body["export"]["features"]).to have_key("search")
    end

    it "handles error responses" do
      stub_request(:post, "https://localhost:5555/api/migrate")
        .to_return(status: 500, body: '{"error":"Internal Server Error"}')

      result = Flipper::Cloud.migrate(flipper)

      expect(result.code).to eq(500)
      expect(result.url).to be_nil
    end

    it "includes error message from response body" do
      stub_request(:post, "https://localhost:5555/api/migrate")
        .to_return(status: 422, body: '{"error":"Invalid export format"}')

      result = Flipper::Cloud.migrate(flipper)

      expect(result.code).to eq(422)
      expect(result.message).to eq("Invalid export format")
    end

    it "returns a failed result when Cloud is unreachable" do
      stub_request(:post, "https://localhost:5555/api/migrate").to_raise(Errno::ECONNREFUSED)

      result = Flipper::Cloud.migrate(flipper)

      expect(result.code).to be_nil
      expect(result.url).to be_nil
      expect(result.message).to start_with("Could not reach Flipper Cloud (Connection refused")
    end

    it "returns a failed result when the response is not valid HTTP" do
      stub_request(:post, "https://localhost:5555/api/migrate").to_raise(Net::HTTPBadResponse.new("wrong status line"))

      result = Flipper::Cloud.migrate(flipper)

      expect(result.url).to be_nil
      expect(result.message).to eq("Could not reach Flipper Cloud (wrong status line)")
    end

    it "does not report local export errors as Cloud being unreachable" do
      allow(flipper).to receive(:export).and_raise(Errno::EISDIR)

      expect { Flipper::Cloud.migrate(flipper) }.to raise_error(Errno::EISDIR)
    end

    it "returns a failed result when the request times out" do
      stub_request(:post, "https://localhost:5555/api/migrate").to_timeout

      result = Flipper::Cloud.migrate(flipper)

      expect(result.url).to be_nil
      expect(result.message).to start_with("Could not reach Flipper Cloud (")
    end

    it "uses FLIPPER_CLOUD_URL environment variable" do
      stub = stub_request(:post, "https://localhost:5555/api/migrate")
        .to_return(body: '{"url":"https://localhost:5555/cloud/setup/abc"}')

      Flipper::Cloud.migrate(flipper)

      expect(stub).to have_been_requested
    end

    it "sends content-type and accept headers" do
      stub = stub_request(:post, "https://localhost:5555/api/migrate")
        .with(headers: {
          "content-type" => "application/json",
          "accept" => "application/json",
        })
        .to_return(body: '{"url":"https://localhost:5555/cloud/setup/abc"}')

      Flipper::Cloud.migrate(flipper)

      expect(stub).to have_been_requested
    end
  end

  describe ".push" do
    it "returns a MigrateResult with code on success" do
      stub_request(:post, "https://localhost:5555/adapter/import")
        .to_return(status: 204, body: "")

      result = Flipper::Cloud.push("test-token", flipper)

      expect(result).to be_a(Flipper::Cloud::MigrateResult)
      expect(result.code).to eq(204)
    end

    it "returns a failed result when Cloud is unreachable" do
      stub_request(:post, "https://localhost:5555/adapter/import").to_raise(SocketError)

      result = Flipper::Cloud.push("test-token", flipper)

      expect(result.code).to be_nil
      expect(result.message).to start_with("Could not reach Flipper Cloud (")
    end

    it "does not report local export errors as Cloud being unreachable" do
      allow(flipper).to receive(:export).and_raise(Errno::EISDIR)

      expect { Flipper::Cloud.push("test-token", flipper) }.to raise_error(Errno::EISDIR)
    end

    it "sends the token as a header" do
      stub = stub_request(:post, "https://localhost:5555/adapter/import")
        .with(headers: {"flipper-cloud-token" => "test-token"})
        .to_return(status: 204, body: "")

      Flipper::Cloud.push("test-token", flipper)

      expect(stub).to have_been_requested
    end

    it "requires a valid HTTPS url when sending the token" do
      invalid_urls = [
        "http://localhost:5555",
        "https://",
        "https:localhost:5555",
        "https://local host:5555",
      ]

      invalid_urls.each do |url|
        ENV["FLIPPER_CLOUD_URL"] = url
        expect { Flipper::Cloud.push("test-token", flipper) }.to raise_error(ArgumentError, /must use https/)
      end
    end

    it "sends gzip-compressed export contents as the body" do
      stub = stub_request(:post, "https://localhost:5555/adapter/import")
        .with(headers: {"content-encoding" => "gzip"})
        .to_return(status: 204, body: "")

      Flipper::Cloud.push("test-token", flipper)

      expect(stub).to have_been_requested
      body = decompress_request_body
      expect(body["version"]).to eq(1)
      expect(body["features"]).to have_key("search")
    end

    it "handles error responses" do
      stub_request(:post, "https://localhost:5555/adapter/import")
        .to_return(status: 401, body: '{"error":"Unauthorized"}')

      result = Flipper::Cloud.push("bad-token", flipper)

      expect(result.code).to eq(401)
    end

    it "includes error message from response body" do
      stub_request(:post, "https://localhost:5555/adapter/import")
        .to_return(status: 401, body: '{"error":"Invalid token"}')

      result = Flipper::Cloud.push("bad-token", flipper)

      expect(result.code).to eq(401)
      expect(result.message).to eq("Invalid token")
    end
  end

  describe Flipper::Cloud::MigrateResult do
    it "includes the HTTP code and message in the failure message" do
      result = Flipper::Cloud::MigrateResult.new(code: 422, message: "Invalid export format")
      expect(result.failure_message("Migration")).to eq("Migration failed (HTTP 422): Invalid export format")
    end

    it "leaves out the HTTP code when there was no response" do
      result = Flipper::Cloud::MigrateResult.new(message: "Could not reach Flipper Cloud")
      expect(result.failure_message("Push")).to eq("Push failed: Could not reach Flipper Cloud")
    end
  end
end
