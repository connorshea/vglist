# frozen_string_literal: true

require 'rails_helper'

RSpec.describe "GraphQL MCP mutations", type: :request do
  let(:admin) { create(:confirmed_admin) }
  let(:challenge) { Base64.urlsafe_encode64(OpenSSL::Digest.digest('SHA256', 'verifier'), padding: false) }

  let(:approve_query) do
    <<~GQL
      mutation ApproveMcpAuthorization(
        $clientId: String!, $redirectUri: String!, $responseType: String!, $codeChallenge: String!,
        $codeChallengeMethod: String!, $state: String, $resource: String, $approve: Boolean!
      ) {
        approveMcpAuthorization(
          clientId: $clientId, redirectUri: $redirectUri, responseType: $responseType, codeChallenge: $codeChallenge,
          codeChallengeMethod: $codeChallengeMethod, state: $state, resource: $resource, approve: $approve
        ) { redirectUrl errors }
      }
    GQL
  end

  let(:request_variables) do
    {
      clientId: 'https://claude.ai/oauth/mcp-oauth-client-metadata',
      redirectUri: 'https://claude.ai/api/mcp/auth_callback',
      responseType: 'code',
      codeChallenge: challenge,
      codeChallengeMethod: 'S256',
      state: 'abc',
      resource: McpOauth.resource_url,
      approve: true
    }
  end

  def graphql(query, variables: {}, user: nil)
    headers = { 'Content-Type' => 'application/json' }
    headers['Authorization'] = "Bearer #{JwtService.encode(user)}" if user
    post graphql_path, params: { query: query, variables: variables }.to_json, headers: headers
    JSON.parse(response.body)
  end

  def approve(user: admin, **overrides)
    graphql(approve_query, variables: request_variables.merge(overrides), user: user)
  end

  def redirect_params(result)
    url = result.dig('data', 'approveMcpAuthorization', 'redirectUrl')
    URI.decode_www_form(URI.parse(url).query).to_h
  end

  describe 'approveMcpAuthorization' do
    it 'redirects back to claude.ai with a code, the state, and the issuer' do
      params = redirect_params(approve)

      expect(params['code']).to start_with('vglc_')
      expect(params).to include('state' => 'abc', 'iss' => McpOauth.issuer)
      expect(McpGrant.consume_code(params['code']).user).to eq(admin)
    end

    it 'redirects with access_denied when the user declines' do
      params = redirect_params(approve(approve: false))

      expect(params).to eq('error' => 'access_denied', 'state' => 'abc', 'iss' => McpOauth.issuer)
      expect(McpGrant.count).to eq(0)
    end

    it 'never redirects to a URL other than claude.ai' do
      result = approve(redirectUri: 'https://evil.example/callback').dig('data', 'approveMcpAuthorization')
      expect(result).to eq('redirectUrl' => nil, 'errors' => ['That redirect URL is not allowed.'])

      result = approve(redirectUri: 'https://evil.example/callback', approve: false).dig('data', 'approveMcpAuthorization')
      expect(result['redirectUrl']).to be_nil
    end

    it "doesn't let non-admins connect" do
      result = approve(user: create(:confirmed_user)).dig('data', 'approveMcpAuthorization')

      expect(result['redirectUrl']).to be_nil
      expect(result['errors']).to eq(['The vglist MCP server is only available to admins right now.'])
      expect(McpGrant.count).to eq(0)
    end

    it 'requires signing in' do
      result = graphql(approve_query, variables: request_variables)
      expect(result['errors'].first['message']).to eq('You must be logged in to connect an app.')
    end
  end

  describe 'mcpConnectedApps and disconnectMcpConnection' do
    let(:connections_query) do
      <<~GQL
        query McpConnections($id: ID!) { user(id: $id) { mcpConnectedApps { id clientName lastUsedAt createdAt } } }
      GQL
    end

    let(:disconnect_query) do
      <<~GQL
        mutation DisconnectMcpConnection($id: ID!) { disconnectMcpConnection(id: $id) { disconnected } }
      GQL
    end

    let!(:grant) { create(:mcp_grant, :connected, user: admin) }

    it 'lists connected clients to their owner only' do
      result = graphql(connections_query, variables: { id: admin.id }, user: admin)
      expect(result.dig('data', 'user', 'mcpConnectedApps')).to contain_exactly(include('id' => grant.id.to_s, 'clientName' => 'Claude'))

      result = graphql(connections_query, variables: { id: admin.id }, user: create(:confirmed_admin))
      expect(result.dig('data', 'user', 'mcpConnectedApps')).to be_nil
    end

    it "doesn't list codes that were never redeemed" do
      create(:mcp_grant, user: admin)
      result = graphql(connections_query, variables: { id: admin.id }, user: admin)
      expect(result.dig('data', 'user', 'mcpConnectedApps').size).to eq(1)
    end

    it 'disconnects a client' do
      result = graphql(disconnect_query, variables: { id: grant.id }, user: admin)

      expect(result.dig('data', 'disconnectMcpConnection', 'disconnected')).to be(true)
      expect(McpGrant.exists?(grant.id)).to be(false)
    end

    it "can't disconnect another user's client" do
      result = graphql(disconnect_query, variables: { id: grant.id }, user: create(:confirmed_admin))

      expect(result['errors'].first['message']).to eq('Connection not found.')
      expect(McpGrant.exists?(grant.id)).to be(true)
    end
  end
end
