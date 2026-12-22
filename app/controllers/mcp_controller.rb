# frozen_string_literal: true

# The MCP server (Model Context Protocol), for connecting vglist to claude.ai
# and ChatGPT.
# It's never public: every request, including `initialize` and `tools/list`,
# needs an OAuth access token from McpOauthController, and only users allowed
# by McpPolicy (admins, for now) can get one or use one.
#
# The server is stateless: each POST is a complete JSON-RPC exchange, answered
# with a single JSON response, so no session or stream outlives the request.
# The tools are in app/mcp/vglist_mcp/tools.
class McpController < ApplicationController
  # Cover URLs from the local disk service (in development and tests) are
  # built from the request's host.
  include ActiveStorage::SetCurrent

  skip_before_action :flag_rejected_token
  before_action :authenticate_mcp_client!

  def handle
    authorize nil, :use?, policy_class: McpPolicy
    mcp_grant.touch_last_used!

    # Rails has already read the body to parse params; let the transport
    # read it again.
    request.body.rewind
    status, headers, body = transport.handle_request(Rack::Request.new(request.env))

    self.status = status
    headers.each { |name, value| response.headers[name] = value }
    self.response_body = body
  end

  private

  def transport
    MCP::Server::Transports::StreamableHTTPTransport.new(
      VglistMcp::Server.build(user: current_user),
      stateless: true,
      enable_json_response: true,
      # Responses are rendered as a whole, so there's no open SSE stream to
      # hold a subscriptions/listen request.
      serve_subscriptions_listen: false,
      # The gem's DNS rebinding check is for servers bound to localhost. This
      # one only accepts bearer tokens, which browsers never attach on their
      # own.
      dns_rebinding_protection: false
    )
  end

  # The user behind the request's access token. The SPA's JWTs aren't
  # accepted here, so ApplicationController's banned-user check and
  # PaperTrail's whodunnit also use this user.
  def current_user
    mcp_grant&.user
  end

  def mcp_grant
    return @mcp_grant if defined?(@mcp_grant)

    @mcp_grant = McpGrant.for_access_token(bearer_token)
  end

  def bearer_token
    header = request.headers['Authorization']
    header&.match(/\ABearer\s+(\S+)\z/i)&.[](1)
  end

  # Missing, expired, or revoked tokens get a 401 that points at the
  # Protected Resource Metadata, which is how clients start the OAuth flow.
  def authenticate_mcp_client!
    return if mcp_grant

    challenge = %(Bearer resource_metadata="#{McpOauth.resource_metadata_url}", scope="#{McpOauth::SCOPE}")
    challenge += ', error="invalid_token"' if bearer_token.present?
    response.headers['WWW-Authenticate'] = challenge
    render json: { error: 'You need to connect your vglist account to use the vglist MCP server.' }, status: :unauthorized
  end

  def user_not_authorized
    render json: { error: 'The vglist MCP server is only available to admins right now.' }, status: :forbidden
  end
end
