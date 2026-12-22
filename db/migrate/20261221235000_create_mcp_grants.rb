# frozen_string_literal: true

# One row per MCP client (e.g. claude.ai) a user has connected through OAuth.
# The row starts as a pending authorization code and then holds the current
# access and refresh tokens, which rotate in place. Only SHA-256 digests of
# codes and tokens are stored.
class CreateMcpGrants < ActiveRecord::Migration[8.1]
  def change
    create_table :mcp_grants do |t|
      t.references :user, null: false, index: true, foreign_key: { on_delete: :cascade }
      t.string :client_id, null: false
      t.string :scope, null: false
      t.string :redirect_uri, null: false

      t.string :authorization_code_digest, index: { unique: true }
      t.string :code_challenge
      t.datetime :code_expires_at

      t.string :access_token_digest, index: { unique: true }
      t.datetime :access_token_expires_at
      t.string :refresh_token_digest, index: { unique: true }
      # Shared by every refresh token the grant has ever issued, so an old one
      # still leads back to the grant. Seeing one again means a refresh
      # token leaked, so the whole grant is revoked.
      t.string :refresh_token_family_digest, index: { unique: true }
      t.datetime :refresh_token_expires_at

      t.datetime :last_used_at
      t.timestamps
    end
  end
end
