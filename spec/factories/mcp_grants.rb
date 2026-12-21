# frozen_string_literal: true

FactoryBot.define do
  factory :mcp_grant do
    user
    client_id { "https://claude.ai/oauth/mcp-oauth-client-metadata" }
    redirect_uri { "https://claude.ai/api/mcp/auth_callback" }
    scope { "library" }

    # A grant whose code was redeemed. Use McpGrant#issue_tokens! in specs
    # that need the plaintext tokens.
    trait :connected do
      sequence(:access_token_digest) { |n| McpGrant.digest("vgla_factory-#{n}") }
      access_token_expires_at { McpGrant::ACCESS_TOKEN_LIFETIME.from_now }
      sequence(:refresh_token_digest) { |n| McpGrant.digest("vglr_factory-#{n}") }
      refresh_token_expires_at { McpGrant::REFRESH_TOKEN_LIFETIME.from_now }
    end
  end
end
