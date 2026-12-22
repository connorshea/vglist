# frozen_string_literal: true

# An MCP client (claude.ai or ChatGPT) that a user has connected to their account with
# OAuth. See McpOauth for the protocol side.
#
# A grant starts out holding a single-use authorization code. Redeeming the
# code issues an access token and a refresh token; each refresh replaces both
# in place. Only SHA-256 digests are stored: codes and tokens are long random
# strings, so a digest is enough to look them up, and a database leak doesn't
# hand out working tokens.
#
# These tokens only work on /mcp. ApplicationController#current_user only
# accepts JWTs, so /graphql and the REST endpoints never accept them.
class McpGrant < ApplicationRecord
  CODE_PREFIX = 'vglc_'
  ACCESS_TOKEN_PREFIX = 'vgla_'
  REFRESH_TOKEN_PREFIX = 'vglr_'

  CODE_LIFETIME = 1.minute
  ACCESS_TOKEN_LIFETIME = 1.hour
  REFRESH_TOKEN_LIFETIME = 30.days
  # How stale `last_used_at` can get before a request updates it, so a burst
  # of tool calls doesn't write to the row on every request.
  LAST_USED_AT_PRECISION = 1.minute

  belongs_to :user

  validates :client_id, presence: true
  validates :redirect_uri, presence: true
  validates :scope, presence: true

  # Grants whose code was redeemed and whose refresh token still works.
  scope :connected, -> { where.not(access_token_digest: nil).where(refresh_token_expires_at: Time.current..) }

  class << self
    # Start a grant for an approved authorization request. Returns the grant
    # and the plaintext authorization code.
    def create_with_code!(user:, client_id:, redirect_uri:, code_challenge:, scope:)
      # Codes nobody redeemed are useless after a minute.
      where(access_token_digest: nil).where(code_expires_at: ...Time.current).delete_all

      code = generate(CODE_PREFIX)
      grant = create!(
        user: user,
        client_id: client_id,
        redirect_uri: redirect_uri,
        scope: scope,
        authorization_code_digest: digest(code),
        code_challenge: code_challenge,
        code_expires_at: CODE_LIFETIME.from_now
      )
      [grant, code]
    end

    # The grant for an unexpired, unused authorization code, or nil. The code
    # is consumed either way, so it can't be tried twice.
    def consume_code(code)
      return nil unless prefixed?(code, CODE_PREFIX)

      transaction do
        grant = lock.find_by(authorization_code_digest: digest(code))
        next nil if grant.nil?

        expired = grant.code_expires_at.nil? || grant.code_expires_at.past?
        grant.update!(authorization_code_digest: nil, code_expires_at: nil)
        expired ? nil : grant
      end
    end

    # The connected grant for an unexpired access token, or nil.
    def for_access_token(token)
      return nil unless prefixed?(token, ACCESS_TOKEN_PREFIX)

      includes(:user).where(access_token_expires_at: Time.current..).find_by(access_token_digest: digest(token))
    end

    # Returns [grant, :ok] for a current refresh token, [nil, :reused] (and
    # revokes the grant) for one that was already rotated away, and
    # [nil, :invalid] otherwise.
    def for_refresh_token(token)
      return [nil, :invalid] unless prefixed?(token, REFRESH_TOKEN_PREFIX)

      token_digest = digest(token)
      grant = where(refresh_token_expires_at: Time.current..).find_by(refresh_token_digest: token_digest)
      return [grant, :ok] if grant

      reused = find_by(previous_refresh_token_digest: token_digest)
      if reused
        reused.destroy!
        return [nil, :reused]
      end

      [nil, :invalid]
    end

    def digest(plaintext)
      OpenSSL::Digest::SHA256.hexdigest(plaintext)
    end

    def generate(prefix)
      "#{prefix}#{SecureRandom.base58(40)}"
    end

    private

    def prefixed?(value, prefix)
      value.is_a?(String) && value.start_with?(prefix)
    end
  end

  # Whether the PKCE code verifier matches this grant's S256 challenge.
  def valid_code_verifier?(verifier)
    return false if code_challenge.blank? || !verifier.is_a?(String)

    expected = Base64.urlsafe_encode64(OpenSSL::Digest::SHA256.digest(verifier), padding: false)
    ActiveSupport::SecurityUtils.secure_compare(expected, code_challenge)
  end

  # Issue a new access and refresh token pair, replacing the current one.
  # Returns the plaintext tokens.
  def issue_tokens!
    access_token = self.class.generate(ACCESS_TOKEN_PREFIX)
    refresh_token = self.class.generate(REFRESH_TOKEN_PREFIX)

    update!(
      code_challenge: nil,
      access_token_digest: self.class.digest(access_token),
      access_token_expires_at: ACCESS_TOKEN_LIFETIME.from_now,
      previous_refresh_token_digest: refresh_token_digest,
      refresh_token_digest: self.class.digest(refresh_token),
      refresh_token_expires_at: REFRESH_TOKEN_LIFETIME.from_now
    )

    { access_token: access_token, refresh_token: refresh_token }
  end

  # A readable name for the client, for the Settings page.
  def client_name
    McpOauth.client_for(client_id)&.fetch(:name) || URI.parse(client_id).host || client_id
  rescue URI::InvalidURIError
    client_id
  end

  def touch_last_used!
    return if last_used_at.present? && last_used_at > LAST_USED_AT_PRECISION.ago

    update_column(:last_used_at, Time.current) # rubocop:disable Rails/SkipsModelValidations
  end
end
