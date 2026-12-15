require 'flipper/adapters/read_only'

RSpec.describe Flipper::UI::Actions::CloudMigrate do
  let(:token) do
    if Rack::Protection::AuthenticityToken.respond_to?(:random_token)
      Rack::Protection::AuthenticityToken.random_token
    else
      'a'
    end
  end

  let(:session) do
    { :csrf => token, 'csrf' => token, '_csrf_token' => token }
  end

  describe "POST /settings/cloud" do
    context "when migration succeeds" do
      before do
        flipper.enable :search
        allow(Flipper::Cloud).to receive(:migrate).and_return(
          Flipper::Cloud::MigrateResult.new(code: 200, url: "https://www.flippercloud.io/cloud/setup/abc123")
        )

        post '/settings/cloud',
          {'authenticity_token' => token},
          'rack.session' => session
      end

      it 'redirects to the cloud URL' do
        expect(last_response.status).to be(302)
        expect(last_response.headers['location']).to eq('https://www.flippercloud.io/cloud/setup/abc123')
      end
    end

    context "when migration fails" do
      before do
        flipper.enable :search
        allow(Flipper::Cloud).to receive(:migrate).and_return(
          Flipper::Cloud::MigrateResult.new(code: 500, url: nil)
        )

        post '/settings/cloud',
          {'authenticity_token' => token},
          'rack.session' => session
      end

      it 'redirects back to settings with error' do
        expect(last_response.status).to be(302)
        expect(last_response.headers['location']).to include('/settings')
        expect(last_response.headers['location']).to include('error=')
      end
    end

    context "when UI is read only" do
      before do
        @original_read_only = Flipper::UI.configuration.read_only
        Flipper::UI.configuration.read_only = true
        allow(Flipper::Cloud).to receive(:migrate)

        post '/settings/cloud',
          {'authenticity_token' => token},
          'rack.session' => session
      end

      after do
        Flipper::UI.configuration.read_only = @original_read_only
      end

      it 'responds with forbidden' do
        expect(last_response.status).to be(403)
      end

      it 'does not migrate' do
        expect(Flipper::Cloud).not_to have_received(:migrate)
      end
    end

    context "when flipper is read only" do
      let(:flipper) { build_flipper(Flipper::Adapters::ReadOnly.new(Flipper::Adapters::Memory.new)) }

      before do
        allow(Flipper::Cloud).to receive(:migrate)

        post '/settings/cloud',
          {'authenticity_token' => token},
          'rack.session' => session
      end

      it 'responds with forbidden' do
        expect(last_response.status).to be(403)
      end

      it 'does not migrate' do
        expect(Flipper::Cloud).not_to have_received(:migrate)
      end
    end

    context "when cloud_recommendation is disabled" do
      before do
        @original_cloud_recommendation = Flipper::UI.configuration.cloud_recommendation
        Flipper::UI.configuration.cloud_recommendation = false
        allow(Flipper::Cloud).to receive(:migrate)

        post '/settings/cloud',
          {'authenticity_token' => token},
          'rack.session' => session
      end

      after do
        Flipper::UI.configuration.cloud_recommendation = @original_cloud_recommendation
      end

      it 'responds with not found' do
        expect(last_response.status).to be(404)
      end

      it 'does not migrate' do
        expect(Flipper::Cloud).not_to have_received(:migrate)
      end
    end
  end
end
