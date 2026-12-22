# frozen_string_literal: true

# OAuth metadata and token endpoints for the MCP server. See McpOauth.
class McpOauthController < ApplicationController
  # These endpoints don't use the SPA's JWT, so there's nothing to authorize
  # with Pundit; each action checks what it needs itself.
  skip_after_action :verify_authorized
  skip_before_action :flag_rejected_token

  # GET /.well-known/oauth-protected-resource(/mcp)
  def protected_resource
    render json: McpOauth.protected_resource_metadata
  end

  # GET /.well-known/oauth-authorization-server
  def authorization_server
    render json: McpOauth.authorization_server_metadata
  end

  # POST /oauth/token
  def token
    # Token responses must never be cached (RFC 6749 section 5.1).
    response.headers['Cache-Control'] = 'no-store'

    case params[:grant_type]
    when 'authorization_code' then exchange_code
    when 'refresh_token' then refresh
    else token_error('unsupported_grant_type')
    end
  end

  private

  # The SPA's JWT is never valid here.
  def current_user
    nil
  end

  def exchange_code
    grant = McpGrant.consume_code(params[:code])
    return token_error('invalid_grant', 'The authorization code is invalid or expired.') if grant.nil?

    if grant.client_id != params[:client_id] || grant.redirect_uri != params[:redirect_uri]
      grant.destroy!
      return token_error('invalid_grant', 'The client ID or redirect URI does not match the authorization request.')
    end

    unless grant.valid_code_verifier?(params[:code_verifier])
      grant.destroy!
      return token_error('invalid_grant', 'The PKCE code verifier is invalid.')
    end

    if params[:resource].present? && params[:resource] != McpOauth.resource_url
      grant.destroy!
      return token_error('invalid_target')
    end

    issue_tokens(grant)
  end

  def refresh
    # One transaction, so the grant stays locked until its token is rotated.
    McpGrant.transaction do
      grant, = McpGrant.for_refresh_token(params[:refresh_token])
      next token_error('invalid_grant', 'The refresh token is invalid or expired.') if grant.nil?
      next token_error('invalid_grant', 'The refresh token was issued to another client.') if grant.client_id != params[:client_id]

      issue_tokens(grant)
    end
  end

  def issue_tokens(grant)
    unless McpPolicy.new(grant.user).use?
      grant.destroy!
      return token_error('invalid_grant', 'This account can no longer use the vglist MCP server.')
    end

    tokens = grant.issue_tokens!
    render json: {
      access_token: tokens[:access_token],
      token_type: 'Bearer',
      expires_in: McpGrant::ACCESS_TOKEN_LIFETIME.to_i,
      refresh_token: tokens[:refresh_token],
      scope: grant.scope
    }
  end

  def token_error(error, description = nil)
    render json: { error: error, error_description: description }.compact, status: :bad_request
  end
end
