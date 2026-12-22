# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'MCP OAuth', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:admin) { create(:confirmed_admin) }
  let(:client_id) { 'https://claude.ai/oauth/mcp-oauth-client-metadata' }
  let(:redirect_uri) { 'https://claude.ai/api/mcp/auth_callback' }
  let(:verifier) { SecureRandom.urlsafe_base64(48) }
  let(:challenge) { Base64.urlsafe_encode64(OpenSSL::Digest::SHA256.digest(verifier), padding: false) }

  def create_code(user: admin)
    _grant, code = McpGrant.create_with_code!(
      user: user, client_id: client_id, redirect_uri: redirect_uri, code_challenge: challenge, scope: 'library'
    )
    code
  end

  def exchange(code, **overrides)
    post '/oauth/token', params: {
      grant_type: 'authorization_code',
      code: code,
      client_id: client_id,
      redirect_uri: redirect_uri,
      code_verifier: verifier,
      resource: McpOauth.resource_url
    }.merge(overrides)
  end

  describe 'metadata' do
    it 'serves the protected resource metadata at both well-known paths' do
      %w[/.well-known/oauth-protected-resource/mcp /.well-known/oauth-protected-resource].each do |path|
        get path
        expect(response.parsed_body).to include(
          'resource' => 'http://localhost:3000/mcp',
          'authorization_servers' => ['http://localhost:3000']
        )
      end
    end

    it 'advertises CIMD, PKCE, and public clients' do
      get '/.well-known/oauth-authorization-server'
      expect(response.parsed_body).to include(
        'issuer' => 'http://localhost:3000',
        'authorization_endpoint' => 'http://localhost:5173/oauth/authorize',
        'token_endpoint' => 'http://localhost:3000/oauth/token',
        'code_challenge_methods_supported' => ['S256'],
        'token_endpoint_auth_methods_supported' => ['none'],
        'client_id_metadata_document_supported' => true
      )
    end
  end

  describe 'POST /oauth/token' do
    it 'exchanges a code for tokens', :aggregate_failures do
      exchange(create_code)

      expect(response).to have_http_status(:ok)
      expect(response.headers['Cache-Control']).to eq('no-store')
      expect(response.parsed_body).to include('token_type' => 'Bearer', 'expires_in' => 3600, 'scope' => 'library')
      expect(response.parsed_body['access_token']).to start_with('vgla_')
      expect(response.parsed_body['refresh_token']).to start_with('vglr_')
    end

    it 'only accepts a code once' do
      code = create_code
      exchange(code)
      exchange(code)

      expect(response).to have_http_status(:bad_request)
      expect(response.parsed_body['error']).to eq('invalid_grant')
    end

    it 'rejects an expired code' do
      code = create_code
      travel 2.minutes do
        exchange(code)
        expect(response.parsed_body['error']).to eq('invalid_grant')
      end
    end

    it 'rejects a wrong code verifier and revokes the grant' do
      exchange(create_code, code_verifier: 'wrong')

      expect(response.parsed_body['error']).to eq('invalid_grant')
      expect(McpGrant.count).to eq(0)
    end

    it 'rejects a mismatched client ID or redirect URI' do
      exchange(create_code, client_id: 'https://claude.ai/other')
      expect(response.parsed_body['error']).to eq('invalid_grant')

      exchange(create_code, redirect_uri: 'https://evil.example/callback')
      expect(response.parsed_body['error']).to eq('invalid_grant')
    end

    it 'rejects a different or missing resource' do
      exchange(create_code, resource: 'https://evil.example/mcp')
      expect(response.parsed_body['error']).to eq('invalid_target')

      exchange(create_code, resource: nil)
      expect(response.parsed_body['error']).to eq('invalid_target')
    end

    it "doesn't issue tokens to users who can't use MCP" do
      exchange(create_code(user: create(:confirmed_user)))

      expect(response.parsed_body['error']).to eq('invalid_grant')
      expect(McpGrant.count).to eq(0)
    end

    it 'refreshes and rotates tokens', :aggregate_failures do
      exchange(create_code)
      refresh_token = response.parsed_body['refresh_token']

      post '/oauth/token', params: { grant_type: 'refresh_token', refresh_token: refresh_token, client_id: client_id }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['refresh_token']).not_to eq(refresh_token)

      post '/oauth/token', params: { grant_type: 'refresh_token', refresh_token: refresh_token, client_id: client_id }
      expect(response.parsed_body['error']).to eq('invalid_grant')
      expect(McpGrant.count).to eq(0)
    end

    it 'rejects a refresh from another client' do
      exchange(create_code)
      post '/oauth/token', params: {
        grant_type: 'refresh_token', refresh_token: response.parsed_body['refresh_token'], client_id: 'https://claude.ai/other'
      }
      expect(response.parsed_body['error']).to eq('invalid_grant')
    end

    it 'stops refreshing once the user is no longer an admin' do
      exchange(create_code)
      admin.update!(role: :member)

      post '/oauth/token', params: { grant_type: 'refresh_token', refresh_token: response.parsed_body['refresh_token'], client_id: client_id }
      expect(response.parsed_body['error']).to eq('invalid_grant')
    end

    it 'rejects other grant types' do
      post '/oauth/token', params: { grant_type: 'client_credentials' }
      expect(response.parsed_body['error']).to eq('unsupported_grant_type')
    end
  end
end
