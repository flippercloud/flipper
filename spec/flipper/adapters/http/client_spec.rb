require "open3"
require "socket"
require "flipper/adapters/http/client"

RSpec.describe Flipper::Adapters::Http::Client do
  describe "#initialize" do
    it "requires url" do
      expect { described_class.new }.to raise_error(KeyError, "key not found: :url")
    end

    it "sets default headers" do
      client = described_class.new(url: "http://example.com")
      expect(client.headers).to eq({
        'content-type' => 'application/json',
        'accept' => 'application/json',
        'user-agent' => "Flipper HTTP Adapter v#{Flipper::VERSION}",
      })
    end

    it "adds custom headers" do
      client = described_class.new(url: "http://example.com", headers: {'custom-header' => 'value'})
      expect(client.headers).to include('custom-header' => 'value')
    end

    it "overrides default headers with custom headers" do
      client = described_class.new(url: "http://example.com", headers: {'content-type' => 'text/plain'})
      expect(client.headers['content-type']).to eq('text/plain')
    end
  end

  it "leaves a URI passed as the url untouched" do
    url = URI("http://example.com/flipper/api/").freeze
    client = described_class.new(url: url)
    expect(client.uri.path).to eq("/flipper/api")
    expect(url.path).to eq("/flipper/api/")
  end

  describe "#add_header" do
    it "can add string header" do
      client = described_class.new(url: "http://example.com")
      client.add_header("key", "value")
      expect(client.headers.fetch("key")).to eq("value")
    end

    it "standardizes key to lowercase" do
      client = described_class.new(url: "http://example.com")
      client.add_header("Content-Type", "value")
      expect(client.headers.fetch("content-type")).to eq("value")
    end

    it "standardizes key to dashes" do
      client = described_class.new(url: "http://example.com")
      client.add_header(:content_type, "value")
      expect(client.headers.fetch("content-type")).to eq("value")
    end

    it "can add symbol header" do
      client = described_class.new(url: "http://example.com")
      client.add_header(:key, "value")
      expect(client.headers.fetch("key")).to eq("value")
    end

    it "overrides existing header" do
      client = described_class.new(url: "http://example.com")
      client.add_header("key", "value 1")
      client.add_header("key", "value 2")
      expect(client.headers.fetch("key")).to eq("value 2")
    end
  end

  describe "#get" do
    [
      ["http://example.com/flipper/api", "/features", "http://example.com/flipper/api/features"],
      ["http://example.com/flipper/api/", "/features", "http://example.com/flipper/api/features"],
      ["http://example.com/", "/features", "http://example.com/features"],
      ["http://example.com/flipper/api?token=abc", "/features?keys=a", "http://example.com/flipper/api/features?token=abc&keys=a"],
    ].each do |url, path, expected|
      it "requests #{expected} for #{path} under #{url}" do
        stub = stub_request(:get, expected)
        described_class.new(url: url).get(path)
        expect(stub).to have_been_requested
      end
    end
  end

  it "makes requests without net/http preloaded" do
    server = TCPServer.new("127.0.0.1", 0)
    port = server.addr[1]
    stop = false
    server_thread = Thread.new do
      until stop
        next unless IO.select([server], nil, nil, 0.05)

        socket = server.accept_nonblock(exception: false)
        next if socket == :wait_readable

        begin
          while IO.select([socket], nil, nil, 1) && (line = socket.gets)
            break if line == "\r\n"
          end
          socket.write("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok")
        rescue IOError, Errno::EPIPE, Errno::ECONNRESET
          # Ignore probes or clients that disconnect early.
        ensure
          socket.close
        end
      end
    end

    # RUBYLIB finds bundled gems (CI installs them outside GEM_HOME) without
    # loading Bundler or WebMock, which would load net/http for us.
    env = { "RUBYLIB" => $LOAD_PATH.join(File::PATH_SEPARATOR) }
    script = <<~RUBY
      require "flipper/adapters/http/client"
      client = Flipper::Adapters::Http::Client.new(
        url: "http://127.0.0.1:#{port}",
        open_timeout: 5,
        read_timeout: 5,
      )
      response = client.get("/features")
      abort "unexpected response: \#{response.code} \#{response.body}" unless response.code == "200" && response.body == "ok"
    RUBY

    _, stderr, status = Bundler.with_unbundled_env do
      Open3.capture3(env, RbConfig.ruby, "-Ilib", "-e", script, chdir: File.expand_path("../../../..", __dir__))
    end

    expect(status).to be_success, stderr
  ensure
    stop = true
    server_thread&.join(5)
    server&.close
  end
end
