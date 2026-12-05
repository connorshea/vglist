# frozen_string_literal: true

require 'net/http'

# A small client for the IGDB API (https://api-docs.igdb.com/).
#
# IGDB authenticates with a Twitch app access token, which is requested once
# per client and is valid for weeks. Requests are spaced out to stay within
# IGDB's limit of 4 requests a second, and a 429 (too many requests) is retried
# a few times with a growing wait.
class IgdbClient
  class Error < StandardError; end

  # IGDB allows 4 requests a second.
  MIN_INTERVAL = 0.25
  # The most results one query can return.
  MAX_LIMIT = 500
  MAX_RETRIES = 3

  def initialize(client_id: ENV['TWITCH_CLIENT_ID'], client_secret: ENV['TWITCH_CLIENT_SECRET'])
    @client_id = client_id
    @client_secret = client_secret
    @next_request_at = 0.0
  end

  # The Twitch app access token, requested the first time it's needed.
  #
  # @return [String]
  # @raise [IgdbClient::Error] if Twitch doesn't return one.
  def access_token
    @access_token ||= begin
      uri = URI('https://id.twitch.tv/oauth2/token')
      uri.query = URI.encode_www_form(client_id: @client_id, client_secret: @client_secret, grant_type: 'client_credentials')
      response = Net::HTTP.post(uri, '')
      token = parse(response)['access_token'] if response.is_a?(Net::HTTPSuccess)
      raise Error, "Could not authenticate with Twitch: #{response.code} #{response.body}" if token.blank?

      token
    end
  end

  # Run an APIcalypse query against an IGDB endpoint.
  #
  # @param endpoint [String] e.g. 'games'
  # @param body [String] the APIcalypse query, e.g. "fields id, slug; where id = 1;"
  # @return [Array<Hash>] the parsed results
  # @raise [IgdbClient::Error] on a non-success response.
  def query(endpoint, body)
    # Authenticate before taking a turn, so a slow token request doesn't eat
    # into the spacing between this request and the next.
    access_token
    attempts = 0
    loop do
      wait_for_turn
      response = post(endpoint, body)
      return parse(response) if response.is_a?(Net::HTTPSuccess)

      attempts += 1
      raise Error, "IGDB #{endpoint} request failed: #{response.code} #{response.body}" unless response.code == '429' && attempts <= MAX_RETRIES

      sleep(attempts)
    end
  end

  private

  def post(endpoint, body)
    uri = URI("https://api.igdb.com/v4/#{endpoint}")
    request = Net::HTTP::Post.new(uri, { 'Client-ID' => @client_id.to_s, 'Authorization' => "Bearer #{access_token}" })
    request.body = body
    Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |http| http.request(request) }
  end

  def parse(response)
    JSON.parse(response.body)
  rescue JSON::ParserError => e
    raise Error, "IGDB returned invalid JSON: #{e.message}"
  end

  def wait_for_turn
    now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    delay = @next_request_at - now
    sleep(delay) if delay.positive?
    @next_request_at = [now, @next_request_at].max + MIN_INTERVAL
  end
end
