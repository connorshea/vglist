# frozen_string_literal: true

# Rate limiting for the endpoints that handle credentials or send email:
# sign in, sign up, password reset, and confirmation resend. These exist both
# as REST endpoints (/api/auth/*, Devise's /users/*) and as GraphQL mutations.
#
# Throttle counters live in Rails.cache. In the test environment (and in
# development with caching disabled) that is a null store, so throttling is a
# no-op there unless a spec swaps in a real store.
module RackAttackConfig
  AUTH_MUTATION_PATTERN = /\b(signIn|signUp|requestPasswordReset|passkeyAuthenticationOptions|signInWithPasskey)\b/
  SIGN_IN_PATTERN = /\bsignIn\b/
  SIGN_UP_PATTERN = /\bsignUp\b/
  EMAIL_DELIVERY_MUTATION_PATTERN = /\b(signUp|requestPasswordReset)\b/

  # Devise and /api/auth endpoints, grouped by what an attacker gains from
  # hammering them.
  SIGN_IN_PATHS = %w[/api/auth/sign_in].freeze
  SIGN_UP_PATHS = %w[/api/auth/sign_up].freeze
  EMAIL_DELIVERY_PATHS = %w[/api/auth/sign_up /users/password /users/confirmation].freeze
  AUTH_PATHS = (SIGN_IN_PATHS + EMAIL_DELIVERY_PATHS).freeze

  # Avatar uploads, which store a file and generate variants.
  AVATAR_UPLOAD_PATHS = %w[/api/users/me/avatar].freeze

  # The MCP server and the OAuth token endpoint claude.ai uses to connect.
  MCP_PATH = '/mcp'
  OAUTH_TOKEN_PATH = '/oauth/token'

  module_function

  # POST, or GET (or HEAD) with a persisted document ID. GET responses served
  # from Cloudflare's cache never get here, which is fine.
  def graphql_request?(req)
    (req.post? || req.get? || req.head?) && path(req) == '/graphql'
  end

  def avatar_upload_request?(req)
    req.post? && AVATAR_UPLOAD_PATHS.include?(path(req))
  end

  def mcp_request?(req)
    path(req) == MCP_PATH
  end

  def oauth_token_request?(req)
    req.post? && path(req) == OAUTH_TOKEN_PATH
  end

  # A digest of the bearer token, so each MCP connection gets its own
  # counter without keeping tokens in the cache. nil without a token.
  def bearer_token_digest(req)
    token = req.get_header('HTTP_AUTHORIZATION').to_s[/\ABearer\s+(\S+)\z/i, 1]
    token && OpenSSL::Digest.hexdigest('SHA256', token)
  end

  def auth_request?(req)
    return false unless req.post? || req.put? || req.patch?

    AUTH_PATHS.include?(path(req)) || graphql_query(req).match?(AUTH_MUTATION_PATTERN)
  end

  def sign_in_request?(req)
    return false unless req.post?

    SIGN_IN_PATHS.include?(path(req)) || graphql_query(req).match?(SIGN_IN_PATTERN)
  end

  def sign_up_request?(req)
    return false unless req.post?

    SIGN_UP_PATHS.include?(path(req)) || graphql_query(req).match?(SIGN_UP_PATTERN)
  end

  def email_delivery_request?(req)
    return false unless req.post?

    EMAIL_DELIVERY_PATHS.include?(path(req)) || graphql_query(req).match?(EMAIL_DELIVERY_MUTATION_PATTERN)
  end

  # The path as the router sees it. Rack::Attack runs before routing, so the
  # raw path can differ from what we match against while still reaching the
  # same action: every route accepts an optional format suffix
  # (`/api/auth/sign_in.json`), and the router squeezes duplicate slashes and
  # ignores a trailing one (`//api/auth/sign_in/`).
  def path(req)
    req.env['vglist.rack_attack.path'] ||=
      ActionDispatch::Journey::Router::Utils.normalize_path(req.path).sub(%r{\.[^/.]+\z}, '')
  end

  # Cloudflare's edge IP ranges, from https://www.cloudflare.com/ips/
  # (last checked 2026-11-09). They rarely change.
  CLOUDFLARE_IP_RANGES = %w[
    173.245.48.0/20 103.21.244.0/22 103.22.200.0/22 103.31.4.0/22
    141.101.64.0/18 108.162.192.0/18 190.93.240.0/20 188.114.96.0/20
    197.234.240.0/22 198.41.128.0/17 162.158.0.0/15 104.16.0.0/13
    104.24.0.0/14 172.64.0.0/13 131.0.72.0/22
    2400:cb00::/32 2606:4700::/32 2803:f800::/32 2405:b500::/32
    2405:8100::/32 2a06:98c0::/29 2c0f:f248::/32
  ].map { |range| IPAddr.new(range) }.freeze

  # The client's IP address.
  #
  # Behind a proxy that puts the client IP in its own header, set
  # CLIENT_IP_HEADER to that header's name. DigitalOcean App Platform uses
  # `DO-Connecting-IP` and puts its ingress server, not the client, in
  # X-Forwarded-For, so without this every visitor would share the ingress's
  # counters. Only set it where the proxy always overwrites the header,
  # otherwise clients could pick their own IP.
  #
  # If the API is also behind our own Cloudflare zone (the api.vglist.co
  # record proxied, so Cloudflare can cache GraphQL GETs), set
  # BEHIND_CLOUDFLARE=true. Then CLIENT_IP_HEADER holds a Cloudflare edge IP
  # shared by many visitors, and the client is in `CF-Connecting-IP` instead.
  # That header is only trusted when CLIENT_IP_HEADER really is a Cloudflare
  # IP, because anyone can send it straight to App Platform's
  # ondigitalocean.app hostname, which skips our zone.
  #
  # Otherwise, use the IP computed by ActionDispatch::RemoteIp (which knows
  # about trusted proxies) and fall back to Rack's best guess.
  def client_ip(req)
    header = ENV.fetch('CLIENT_IP_HEADER', nil)
    if header.present?
      forwarded = req.get_header("HTTP_#{header.upcase.tr('-', '_')}")&.strip
      if forwarded.present?
        cloudflare_client = req.get_header('HTTP_CF_CONNECTING_IP')&.strip
        return cloudflare_client if cloudflare_client.present? && behind_cloudflare? && cloudflare_ip?(forwarded)

        return forwarded
      end
    end

    req.env['action_dispatch.remote_ip']&.to_s || req.ip
  end

  def behind_cloudflare?
    ENV['BEHIND_CLOUDFLARE'] == 'true'
  end

  def cloudflare_ip?(ip)
    address = IPAddr.new(ip)
    CLOUDFLARE_IP_RANGES.any? { |range| range.include?(address) }
  rescue IPAddr::Error
    false
  end

  # The email the request is acting on, normalized so "Foo@Example.com " and
  # "foo@example.com" share a counter. Returns nil when there isn't one.
  def email(req)
    raw =
      if path(req) == '/graphql'
        graphql_email(req)
      elsif path(req).start_with?('/users/')
        dig_param(req, 'user', 'email')
      else
        dig_param(req, 'email')
      end

    raw = raw.to_s.strip.downcase
    raw.presence
  end

  def graphql_query(req)
    return '' unless path(req) == '/graphql'

    graphql_body(req)['query'].to_s
  end

  def graphql_email(req)
    body = graphql_body(req)
    variables = body['variables']
    variables = parse_json(variables) if variables.is_a?(String)
    return variables['email'] if variables.is_a?(Hash) && variables['email'].present?

    # Fall back to an inline literal, e.g. `signIn(email: "foo@example.com", ...)`.
    body['query'].to_s[/\bemail:\s*"([^"]*)"/, 1]
  end

  # Parse and memoize the GraphQL request body. graphql-request posts JSON,
  # which Rack::Request#params does not parse, so read the raw body and
  # rewind it for the app.
  def graphql_body(req)
    req.env['vglist.rack_attack.graphql_body'] ||=
      if req.media_type == 'application/json'
        raw = req.body&.read
        req.body&.rewind
        parsed = parse_json(raw)
        parsed.is_a?(Hash) ? parsed : {}
      else
        params = safe_params(req)
        params.is_a?(Hash) ? params : {}
      end
  end

  def dig_param(req, *keys)
    params = safe_params(req)
    return nil unless params.is_a?(Hash)

    value = params.dig(*keys)
    value.is_a?(String) ? value : nil
  rescue TypeError
    nil
  end

  def safe_params(req)
    req.params
  rescue StandardError
    {}
  end

  def parse_json(raw)
    return {} if raw.blank?

    JSON.parse(raw)
  rescue JSON::ParserError
    {}
  end
end

Rack::Attack.cache.store = Rails.cache

# Per-IP cap on all GraphQL requests, so a scraper can't page through the
# whole catalog as fast as the server will answer. Normal browsing sends a few
# requests per page, well under this. Counters live in Rails.cache, which is
# per Puma worker in production, so the effective limit is this times the
# number of workers. GRAPHQL_RATE_LIMIT overrides the per-minute limit.
Rack::Attack.throttle('graphql/ip', limit: ENV.fetch('GRAPHQL_RATE_LIMIT', 120).to_i, period: 1.minute) do |req|
  RackAttackConfig.client_ip(req) if RackAttackConfig.graphql_request?(req)
end

# Per-IP cap across every credential endpoint, so a single client can't
# spray guesses across many accounts or trigger unbounded email delivery.
Rack::Attack.throttle('auth/ip', limit: 20, period: 1.minute) do |req|
  RackAttackConfig.client_ip(req) if RackAttackConfig.auth_request?(req)
end

# Per-IP cap on sign-up attempts, much tighter than auth/ip because each
# successful one leaves a users row and sends a confirmation email. It counts
# attempts, not accounts: failed tries (taken username, short password,
# expired Turnstile token) count too, and so does everyone behind the same
# NAT. Turnstile is the main defense, so this is a backstop with room for a
# few fumbles. Like the others, the counter is per Puma worker (see the
# graphql/ip comment above), but don't count on that to loosen it.
Rack::Attack.throttle('sign_up/ip', limit: 10, period: 1.hour) do |req|
  RackAttackConfig.client_ip(req) if RackAttackConfig.sign_up_request?(req)
end

# Per-account cap on password guesses, regardless of source IP.
Rack::Attack.throttle('auth/sign_in/email', limit: 10, period: 5.minutes) do |req|
  RackAttackConfig.email(req) if RackAttackConfig.sign_in_request?(req)
end

# Per-address cap on emails we'll send (sign up, password reset,
# confirmation resend), to prevent mail-bombing a victim's inbox.
Rack::Attack.throttle('auth/email_delivery/email', limit: 5, period: 15.minutes) do |req|
  RackAttackConfig.email(req) if RackAttackConfig.email_delivery_request?(req)
end

# Per-IP cap on avatar uploads. Each one stores a file and generates three
# variants, so keep it well below anything a person would hit by retrying.
Rack::Attack.throttle('avatar_upload/ip', limit: 10, period: 1.minute) do |req|
  RackAttackConfig.client_ip(req) if RackAttackConfig.avatar_upload_request?(req)
end

# MCP server limits, separate from graphql/ip so MCP traffic can't eat the
# SPA's budget. A chat turn makes a handful of tool calls, so these leave
# plenty of room for normal use while stopping a runaway client.
# Per connection (access token), and per IP across all connections. Every
# Claude and ChatGPT user reaches us from those apps' shared egress IPs, so
# the per-IP limits are a backstop against floods, sized for many users at
# once; the per-token limit is the one that stops a single runaway client.
Rack::Attack.throttle('mcp/token', limit: 80, period: 1.minute) do |req|
  RackAttackConfig.bearer_token_digest(req) if RackAttackConfig.mcp_request?(req)
end

Rack::Attack.throttle('mcp/ip', limit: 600, period: 1.minute) do |req|
  RackAttackConfig.client_ip(req) if RackAttackConfig.mcp_request?(req)
end

# Requests without a token only get a 401, so they need far less room.
# Guessing tokens is covered by mcp/ip (they are 40 random characters).
Rack::Attack.throttle('mcp/unauthenticated/ip', limit: 60, period: 1.minute) do |req|
  RackAttackConfig.client_ip(req) if RackAttackConfig.mcp_request?(req) && RackAttackConfig.bearer_token_digest(req).nil?
end

# Code exchanges and refreshes. Each connection refreshes about once an hour,
# all of them from the same shared Claude and ChatGPT IPs.
Rack::Attack.throttle('oauth/token/ip', limit: 120, period: 1.minute) do |req|
  RackAttackConfig.client_ip(req) if RackAttackConfig.oauth_token_request?(req)
end

Rack::Attack.throttled_responder = lambda do |req|
  match_data = req.env['rack.attack.match_data'] || {}
  period = match_data[:period].to_i
  retry_after = period.positive? ? (period - (Time.now.to_i % period)) : 60
  message = 'Too many requests. Please try again later.'

  [
    429,
    { 'Content-Type' => 'application/json', 'Retry-After' => retry_after.to_s },
    # Include both the REST (`error`) and GraphQL (`errors`) shapes so every
    # client renders the message.
    [{ error: message, errors: [{ message: message }] }.to_json]
  ]
end
