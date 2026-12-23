# frozen_string_literal: true

require 'rails_helper'

RSpec.describe "Rack::Attack throttling", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:user) { create(:confirmed_user) }

  # Rails.cache is a null store in test, so swap in a real store for these
  # examples and start each one with empty counters.
  #
  # Rack::Attack counts requests in epoch-aligned windows (Time.now.to_i /
  # period), so an example that straddles a window boundary sees its counter
  # reset and the throttle never fires. Freeze time at the top of an hour,
  # which is aligned to every throttle period (1, 5 and 15 minutes, 1 hour),
  # so all requests in an example land in the same window.
  around(:each) do |example|
    original_store = Rack::Attack.cache.store
    Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new
    Rack::Attack.reset!
    travel_to(Time.current.beginning_of_hour) { example.run }
  ensure
    Rack::Attack.cache.store = original_store
  end

  def sign_in_query
    <<~GQL
      mutation SignIn($email: String!, $password: String!) {
        signIn(email: $email, password: $password) { token errors }
      }
    GQL
  end

  def graphql_sign_in(email:, password:, ip: '1.2.3.4')
    post graphql_path,
      params: { query: sign_in_query, variables: { email: email, password: password } }.to_json,
      headers: { 'Content-Type' => 'application/json', 'REMOTE_ADDR' => ip }
  end

  describe "per-email sign-in throttle" do
    it "blocks password guesses against one account after the limit, regardless of IP", :aggregate_failures do
      10.times do |i|
        post api_auth_sign_in_path, params: { email: user.email, password: "wrong" }, headers: { 'REMOTE_ADDR' => "10.0.0.#{i}" }
        expect(response).to have_http_status(:unauthorized)
      end

      post api_auth_sign_in_path, params: { email: user.email.upcase, password: "wrong" }, headers: { 'REMOTE_ADDR' => '10.0.0.99' }
      expect(response).to have_http_status(:too_many_requests)
      expect(response.headers['Retry-After']).to be_present
      json = JSON.parse(response.body)
      expect(json['error']).to eq("Too many requests. Please try again later.")
      expect(json['errors'].first['message']).to eq("Too many requests. Please try again later.")

      # The correct password is also blocked while throttled.
      post api_auth_sign_in_path, params: { email: user.email, password: "password" }, headers: { 'REMOTE_ADDR' => '10.0.0.100' }
      expect(response).to have_http_status(:too_many_requests)

      # Other accounts are unaffected.
      other = create(:confirmed_user)
      post api_auth_sign_in_path, params: { email: other.email, password: "password" }, headers: { 'REMOTE_ADDR' => '10.0.0.101' }
      expect(response).to have_http_status(:success)
    end

    it "shares the counter between the REST endpoint and the GraphQL signIn mutation (JSON body)", :aggregate_failures do
      5.times do
        post api_auth_sign_in_path, params: { email: user.email, password: "wrong" }
      end
      5.times do |i|
        graphql_sign_in(email: user.email, password: "wrong", ip: "10.1.0.#{i}")
        expect(response).to have_http_status(:success)
        expect(JSON.parse(response.body).dig('data', 'signIn', 'errors')).to eq(["Invalid email or password."])
      end

      graphql_sign_in(email: user.email, password: "wrong", ip: '10.1.0.50')
      expect(response).to have_http_status(:too_many_requests)
      expect(JSON.parse(response.body)['errors'].first['message']).to eq("Too many requests. Please try again later.")
    end

    it "reads an inline email literal from the GraphQL query", :aggregate_failures do
      query = %(mutation { signIn(email: "#{user.email}", password: "wrong") { token errors } })
      10.times do |i|
        post graphql_path, params: { query: query }, headers: { 'REMOTE_ADDR' => "10.2.0.#{i}" }
        expect(response).to have_http_status(:success)
      end

      post graphql_path, params: { query: query }, headers: { 'REMOTE_ADDR' => '10.2.0.50' }
      expect(response).to have_http_status(:too_many_requests)
    end
  end

  describe "per-email email-delivery throttle" do
    it "limits password reset requests for one address", :aggregate_failures do
      5.times do |i|
        post user_password_path, params: { user: { email: user.email } }, headers: { 'REMOTE_ADDR' => "10.3.0.#{i}" }
        expect(response).to have_http_status(:success)
      end

      post user_password_path, params: { user: { email: user.email } }, headers: { 'REMOTE_ADDR' => '10.3.0.50' }
      expect(response).to have_http_status(:too_many_requests)
    end

    it "limits requestPasswordReset mutations for one address", :aggregate_failures do
      query = <<~GQL
        mutation Reset($email: String!) { requestPasswordReset(email: $email) { message } }
      GQL
      5.times do |i|
        post graphql_path,
          params: { query: query, variables: { email: user.email } }.to_json,
          headers: { 'Content-Type' => 'application/json', 'REMOTE_ADDR' => "10.4.0.#{i}" }
        expect(response).to have_http_status(:success)
      end

      post graphql_path,
        params: { query: query, variables: { email: user.email } }.to_json,
        headers: { 'Content-Type' => 'application/json', 'REMOTE_ADDR' => '10.4.0.50' }
      expect(response).to have_http_status(:too_many_requests)
    end
  end

  describe "per-IP sign-up throttle" do
    let(:sign_up_query) do
      <<~GQL
        mutation SignUp($username: String!, $email: String!, $password: String!, $passwordConfirmation: String!) {
          signUp(username: $username, email: $email, password: $password, passwordConfirmation: $passwordConfirmation) { message errors }
        }
      GQL
    end

    def graphql_sign_up(index, ip:)
      post graphql_path,
        params: {
          query: sign_up_query,
          variables: { username: "signup#{index}", email: "signup#{index}@example.com", password: "password123", passwordConfirmation: "password123" }
        }.to_json,
        headers: { 'Content-Type' => 'application/json', 'REMOTE_ADDR' => ip }
    end

    it "allows 10 sign-up attempts an hour from one IP across GraphQL and REST", :aggregate_failures do
      8.times do |i|
        graphql_sign_up(i, ip: '10.9.0.1')
        expect(JSON.parse(response.body).dig('data', 'signUp', 'errors')).to be_empty
      end
      2.times do |i|
        post api_auth_sign_up_path,
          params: { username: "rest#{i}", email: "rest#{i}@example.com", password: "password123", password_confirmation: "password123" },
          headers: { 'REMOTE_ADDR' => '10.9.0.1' }
        expect(response).to have_http_status(:created)
      end

      graphql_sign_up(99, ip: '10.9.0.1')
      expect(response).to have_http_status(:too_many_requests)

      # A different client is unaffected.
      graphql_sign_up(101, ip: '10.9.0.2')
      expect(JSON.parse(response.body).dig('data', 'signUp', 'errors')).to be_empty
    end

    it "counts failed attempts too", :aggregate_failures do
      10.times do |i|
        post api_auth_sign_up_path,
          params: { username: "", email: "fail#{i}@example.com", password: "short", password_confirmation: "mismatch" },
          headers: { 'REMOTE_ADDR' => '10.9.2.1' }
        expect(response).to have_http_status(:unprocessable_content)
      end

      graphql_sign_up(200, ip: '10.9.2.1')
      expect(response).to have_http_status(:too_many_requests)
    end

    it "does not count sign-ins", :aggregate_failures do
      6.times do
        graphql_sign_in(email: user.email, password: "password", ip: '10.9.1.1')
        expect(response).to have_http_status(:success)
      end
    end
  end

  describe "per-IP throttle" do
    it "blocks a single client spraying attempts across many accounts", :aggregate_failures do
      20.times do |i|
        post api_auth_sign_in_path, params: { email: "user#{i}@example.com", password: "wrong" }, headers: { 'REMOTE_ADDR' => '10.5.0.1' }
        expect(response).to have_http_status(:unauthorized)
      end

      post api_auth_sign_in_path, params: { email: "user99@example.com", password: "wrong" }, headers: { 'REMOTE_ADDR' => '10.5.0.1' }
      expect(response).to have_http_status(:too_many_requests)

      # A different client is unaffected.
      post api_auth_sign_in_path, params: { email: "user99@example.com", password: "wrong" }, headers: { 'REMOTE_ADDR' => '10.5.0.2' }
      expect(response).to have_http_status(:unauthorized)
    end

    it "counts passkey sign-in mutations", :aggregate_failures do
      options_query = 'mutation PasskeyAuthenticationOptions { passkeyAuthenticationOptions { options } }'
      sign_in_query = 'mutation SignInWithPasskey($response: JSON!) { signInWithPasskey(response: $response) { token errors } }'

      10.times do
        post graphql_path, params: { query: options_query }, headers: { 'REMOTE_ADDR' => '10.7.0.1' }
        expect(response).to have_http_status(:success)
        post graphql_path,
          params: { query: sign_in_query, variables: { response: { id: 'x' } }.to_json },
          headers: { 'REMOTE_ADDR' => '10.7.0.1' }
        expect(response).to have_http_status(:success)
      end

      post graphql_path, params: { query: options_query }, headers: { 'REMOTE_ADDR' => '10.7.0.1' }
      expect(response).to have_http_status(:too_many_requests)
    end

    it "does not count ordinary GraphQL queries", :aggregate_failures do
      25.times do
        post graphql_path, params: { query: '{ games(first: 1) { nodes { id } } }' }, headers: { 'REMOTE_ADDR' => '10.6.0.1' }
        expect(response).to have_http_status(:success)
      end
    end
  end

  # Rack::Attack runs before routing, so it must match the same paths the
  # router does: optional format suffix, duplicate and trailing slashes.
  describe "path variants" do
    it "counts format-suffixed and slash-variant sign-in paths against the same email", :aggregate_failures do
      paths = ['/api/auth/sign_in.json', '/api/auth/sign_in/', '//api/auth/sign_in', '/api/auth/sign_in.json/']
      10.times do |i|
        post paths[i % paths.length], params: { email: user.email, password: "wrong" }, headers: { 'REMOTE_ADDR' => "10.7.0.#{i}" }
        expect(response).to have_http_status(:unauthorized)
      end

      post '/api/auth/sign_in.json', params: { email: user.email, password: "wrong" }, headers: { 'REMOTE_ADDR' => '10.7.0.50' }
      expect(response).to have_http_status(:too_many_requests)
    end

    it "throttles GraphQL sign-in mutations sent to /graphql.json", :aggregate_failures do
      10.times do |i|
        post '/graphql.json',
          params: { query: sign_in_query, variables: { email: user.email, password: "wrong" } }.to_json,
          headers: { 'Content-Type' => 'application/json', 'REMOTE_ADDR' => "10.8.0.#{i}" }
        expect(response).to have_http_status(:success)
      end

      graphql_sign_in(email: user.email, password: "wrong", ip: '10.8.0.50')
      expect(response).to have_http_status(:too_many_requests)
    end

    it "limits password reset requests sent with a format suffix", :aggregate_failures do
      5.times do |i|
        post '/users/password.json', params: { user: { email: user.email } }, headers: { 'REMOTE_ADDR' => "10.9.0.#{i}" }
        expect(response).not_to have_http_status(:too_many_requests)
      end

      post '/users/password.json', params: { user: { email: user.email } }, headers: { 'REMOTE_ADDR' => '10.9.0.50' }
      expect(response).to have_http_status(:too_many_requests)
    end
  end

  describe "client IP header" do
    def sign_in_from(proxy_ip, client_ip, email: "nobody-#{SecureRandom.hex(4)}@example.com")
      post api_auth_sign_in_path,
        params: { email: email, password: "wrong" },
        headers: { 'REMOTE_ADDR' => proxy_ip, 'DO-Connecting-IP' => client_ip }
    end

    it "counts clients behind the same proxy separately when CLIENT_IP_HEADER is set", :aggregate_failures do
      with_environment('CLIENT_IP_HEADER' => 'DO-Connecting-IP') do
        20.times { |i| sign_in_from('10.10.0.1', "203.0.113.#{i}") }
        expect(response).to have_http_status(:unauthorized)

        21.times { sign_in_from('10.10.0.1', '198.51.100.7') }
        expect(response).to have_http_status(:too_many_requests)
      end
    end

    it "ignores the header when CLIENT_IP_HEADER is not set" do
      21.times { |i| sign_in_from('10.10.0.2', "203.0.113.#{i}") }
      expect(response).to have_http_status(:too_many_requests)
    end

    context "when BEHIND_CLOUDFLARE is set" do
      def sign_in_via(connecting_ip, cloudflare_client_ip)
        post api_auth_sign_in_path,
          params: { email: "nobody-#{SecureRandom.hex(4)}@example.com", password: "wrong" },
          headers: { 'DO-Connecting-IP' => connecting_ip, 'CF-Connecting-IP' => cloudflare_client_ip }
      end

      around(:each) do |example|
        with_environment('CLIENT_IP_HEADER' => 'DO-Connecting-IP', 'BEHIND_CLOUDFLARE' => 'true') { example.run }
      end

      it "counts clients behind the same Cloudflare edge IP separately", :aggregate_failures do
        25.times { |i| sign_in_via('172.68.10.1', "203.0.113.#{i}") }
        expect(response).to have_http_status(:unauthorized)

        21.times { sign_in_via('172.68.10.1', '198.51.100.8') }
        expect(response).to have_http_status(:too_many_requests)
      end

      it "counts IPv6 Cloudflare edge IPs too" do
        expect(RackAttackConfig.cloudflare_ip?('2606:4700:10::6816:1')).to be(true)
      end

      it "ignores CF-Connecting-IP from a client that isn't Cloudflare" do
        21.times { |i| sign_in_via('198.51.100.9', "203.0.113.#{i}") }
        expect(response).to have_http_status(:too_many_requests)
      end

      it "ignores an unparseable connecting IP" do
        expect(RackAttackConfig.cloudflare_ip?('not an ip')).to be(false)
      end
    end

    it "ignores CF-Connecting-IP unless BEHIND_CLOUDFLARE is set" do
      with_environment('CLIENT_IP_HEADER' => 'DO-Connecting-IP') do
        21.times do |i|
          post api_auth_sign_in_path,
            params: { email: "nobody-#{SecureRandom.hex(4)}@example.com", password: "wrong" },
            headers: { 'DO-Connecting-IP' => '172.68.10.2', 'CF-Connecting-IP' => "203.0.113.#{i}" }
        end
        expect(response).to have_http_status(:too_many_requests)
      end
    end
  end

  describe "per-IP avatar upload throttle" do
    def upload_from(ip)
      post '/api/users/me/avatar', headers: { 'REMOTE_ADDR' => ip }
    end

    it "blocks a client sending more than 10 avatar uploads a minute", :aggregate_failures do
      10.times { upload_from('10.12.0.1') }
      expect(response).to have_http_status(:unauthorized)

      upload_from('10.12.0.1')
      expect(response).to have_http_status(:too_many_requests)

      # A different client is unaffected.
      upload_from('10.12.0.2')
      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "MCP throttles" do
    def mcp_from(ip, token: nil)
      headers = { 'REMOTE_ADDR' => ip, 'Content-Type' => 'application/json' }
      headers['Authorization'] = "Bearer #{token}" if token
      post '/mcp', params: { jsonrpc: '2.0', id: 1, method: 'ping' }.to_json, headers: headers
    end

    it "limits each access token to 80 requests a minute", :aggregate_failures do
      80.times { |i| mcp_from("10.14.0.#{i}", token: 'vgla_one') }
      expect(response).to have_http_status(:unauthorized)

      mcp_from('10.14.1.1', token: 'vgla_one')
      expect(response).to have_http_status(:too_many_requests)

      # Another token is unaffected.
      mcp_from('10.14.1.2', token: 'vgla_two')
      expect(response).to have_http_status(:unauthorized)
    end

    it "limits requests without a token to 60 a minute per IP", :aggregate_failures do
      60.times { mcp_from('10.15.0.1') }
      expect(response).to have_http_status(:unauthorized)

      mcp_from('10.15.0.1')
      expect(response).to have_http_status(:too_many_requests)
    end

    it "limits each IP to 600 MCP requests a minute across tokens" do
      600.times { |i| mcp_from('10.16.0.1', token: "vgla_#{i}") }
      mcp_from('10.16.0.1', token: 'vgla_fresh')
      expect(response).to have_http_status(:too_many_requests)
    end

    it "limits OAuth token requests to 120 a minute per IP", :aggregate_failures do
      120.times { post '/oauth/token', params: { grant_type: 'nope' }, headers: { 'REMOTE_ADDR' => '10.17.0.1' } }
      expect(response).to have_http_status(:bad_request)

      post '/oauth/token', params: { grant_type: 'nope' }, headers: { 'REMOTE_ADDR' => '10.17.0.1' }
      expect(response).to have_http_status(:too_many_requests)
    end
  end

  describe "per-IP GraphQL throttle" do
    def graphql_from(ip)
      post graphql_path, params: { query: '{ __typename }' }, headers: { 'REMOTE_ADDR' => ip }
    end

    it "blocks a client sending more than 120 GraphQL requests a minute", :aggregate_failures do
      120.times { graphql_from('10.11.0.1') }
      expect(response).to have_http_status(:success)

      graphql_from('10.11.0.1')
      expect(response).to have_http_status(:too_many_requests)
      expect(response.parsed_body['errors'].first['message']).to eq('Too many requests. Please try again later.')

      # A different client is unaffected.
      graphql_from('10.11.0.2')
      expect(response).to have_http_status(:success)
    end

    it "counts GET requests too" do
      document = OperationAllowlist.operations.fetch('GetHeroCovers')
      params = { operationName: 'GetHeroCovers', documentId: "sha256:#{Digest::SHA256.hexdigest(document)}" }
      120.times { get graphql_path, params: params, headers: { 'REMOTE_ADDR' => '10.11.0.3' } }

      graphql_from('10.11.0.3')
      expect(response).to have_http_status(:too_many_requests)
    end
  end
end
