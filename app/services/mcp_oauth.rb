# frozen_string_literal: true

# The smallest OAuth 2.1 authorization server that lets claude.ai and ChatGPT
# connect to the MCP server at /mcp, following MCP's authorization spec.
#
# - Clients find us through the Protected Resource Metadata (RFC 9728) and
#   Authorization Server Metadata (RFC 8414) documents below.
# - Clients identify themselves with a Client ID Metadata Document URL. We
#   don't fetch it: only the client IDs in CLIENTS are accepted, each only
#   with its own callback URLs, so a code can only ever go back to that app.
# - The consent page is the SPA's /oauth/authorize route, which approves the
#   request through the approveMcpAuthorization mutation (the SPA's JWT lives
#   in localStorage, so the API can't render the page itself).
# - Codes are exchanged and refreshed at POST /oauth/token (McpOauthController).
module McpOauth
  SCOPE = 'library'

  # The apps that can connect, by the host of their client ID URL.
  # - claude.ai on the web, desktop, and mobile all use one callback.
  # - ChatGPT uses the stable callback for servers that send `iss` (we do),
  #   or a per-app one: https://developers.openai.com/plugins/build/auth
  CLIENTS = {
    'claude.ai' => {
      name: 'Claude',
      redirect_uris: [%r{\Ahttps://claude\.ai/api/mcp/auth_callback\z}]
    },
    'chatgpt.com' => {
      name: 'ChatGPT',
      redirect_uris: [
        %r{\Ahttps://chatgpt\.com/connector_platform_oauth_redirect\z},
        %r{\Ahttps://chatgpt\.com/connector/oauth/[A-Za-z0-9_-]+\z}
      ]
    }
  }.freeze

  module_function

  # The API's origin, e.g. https://api.vglist.co. This is the issuer, and the
  # MCP server lives under it.
  def api_origin
    options = Rails.application.routes.default_url_options
    protocol = options[:protocol] || 'http'
    port = options[:port] ? ":#{options[:port]}" : ''
    "#{protocol.delete_suffix('://')}://#{options[:host]}#{port}"
  end

  def issuer
    api_origin
  end

  def resource_url
    "#{api_origin}/mcp"
  end

  def resource_metadata_url
    "#{api_origin}/.well-known/oauth-protected-resource/mcp"
  end

  def frontend_url
    ENV.fetch('FRONTEND_URL', 'http://localhost:5173')
  end

  def protected_resource_metadata
    {
      resource: resource_url,
      authorization_servers: [issuer],
      scopes_supported: [SCOPE],
      bearer_methods_supported: ['header'],
      resource_name: 'vglist'
    }
  end

  def authorization_server_metadata
    {
      issuer: issuer,
      authorization_endpoint: "#{frontend_url}/oauth/authorize",
      token_endpoint: "#{api_origin}/oauth/token",
      scopes_supported: [SCOPE],
      response_types_supported: ['code'],
      response_modes_supported: ['query'],
      grant_types_supported: %w[authorization_code refresh_token],
      code_challenge_methods_supported: ['S256'],
      # Public clients only; Claude and ChatGPT need "none" to pick CIMD.
      token_endpoint_auth_methods_supported: ['none'],
      client_id_metadata_document_supported: true,
      authorization_response_iss_parameter_supported: true
    }
  end

  # Why an authorization request can't be approved, or nil if it can.
  def authorization_request_error(client_id:, redirect_uri:, response_type:, code_challenge:, code_challenge_method:, resource:)
    client = client_for(client_id)
    return 'Unknown client.' unless client
    return 'That redirect URL is not allowed.' unless client[:redirect_uris].any? { |pattern| pattern.match?(redirect_uri.to_s) }
    return 'Only the authorization code flow is supported.' unless response_type == 'code'
    return 'A PKCE S256 code challenge is required.' unless code_challenge_method == 'S256' && valid_code_challenge?(code_challenge)
    # Required, not just checked when present: it's what stops another MCP
    # server from sending its users here for a token it can use on vglist.
    # MCP clients always have to send it.
    return 'That resource is not this MCP server.' unless resource == resource_url

    nil
  end

  # The CLIENTS entry for an HTTPS client ID URL, or nil.
  def client_for(client_id)
    uri = URI.parse(client_id.to_s)
    return unless uri.is_a?(URI::HTTPS) && uri.path.present? && uri.userinfo.nil? && uri.port == 443

    CLIENTS[uri.host]
  rescue URI::InvalidURIError
    nil
  end

  # A base64url SHA-256 digest is 43 characters.
  def valid_code_challenge?(code_challenge)
    code_challenge.is_a?(String) && code_challenge.match?(/\A[A-Za-z0-9_-]{43}\z/)
  end

  # The redirect URI with OAuth response parameters added, including the
  # issuer (RFC 9207). `redirect_uri` must already be validated.
  def redirect_url(redirect_uri, params)
    uri = URI.parse(redirect_uri)
    query = URI.decode_www_form(uri.query.to_s) + params.merge(iss: issuer).compact.map { |key, value| [key.to_s, value] }
    uri.query = URI.encode_www_form(query)
    uri.to_s
  end
end
