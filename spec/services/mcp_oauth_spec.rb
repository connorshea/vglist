# frozen_string_literal: true

require 'rails_helper'

RSpec.describe McpOauth do
  describe '.authorization_request_error' do
    let(:valid) do
      {
        client_id: 'https://claude.ai/oauth/mcp-oauth-client-metadata',
        redirect_uri: 'https://claude.ai/api/mcp/auth_callback',
        response_type: 'code',
        code_challenge: 'a' * 43,
        code_challenge_method: 'S256',
        resource: 'http://localhost:3000/mcp'
      }
    end

    it 'accepts a request from claude.ai' do
      expect(described_class.authorization_request_error(**valid)).to be_nil
      expect(described_class.authorization_request_error(**valid, resource: nil)).to be_nil
    end

    it 'rejects other clients and redirect URIs' do
      expect(described_class.authorization_request_error(**valid, client_id: 'https://evil.example/client')).to eq('Unknown client.')
      expect(described_class.authorization_request_error(**valid, client_id: 'http://claude.ai/client')).to eq('Unknown client.')
      expect(described_class.authorization_request_error(**valid, redirect_uri: 'http://localhost:1234/callback')).to eq('That redirect URL is not allowed.')
    end

    it 'requires the code flow with S256 PKCE' do
      expect(described_class.authorization_request_error(**valid, response_type: 'token')).to be_present
      expect(described_class.authorization_request_error(**valid, code_challenge_method: 'plain')).to be_present
      expect(described_class.authorization_request_error(**valid, code_challenge: 'short')).to be_present
    end

    it 'rejects other resources' do
      expect(described_class.authorization_request_error(**valid, resource: 'https://evil.example/mcp')).to be_present
    end
  end

  describe '.redirect_url' do
    it 'adds the response parameters and the issuer' do
      url = described_class.redirect_url('https://claude.ai/api/mcp/auth_callback', code: 'abc', state: 'x y')
      expect(url).to eq('https://claude.ai/api/mcp/auth_callback?code=abc&state=x+y&iss=http%3A%2F%2Flocalhost%3A3000')
    end
  end
end
