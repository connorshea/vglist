# frozen_string_literal: true

require 'rails_helper'

RSpec.describe IgdbClient do
  let(:client) { described_class.new(client_id: 'id', client_secret: 'secret') }

  before(:each) do
    stub_request(:post, %r{id\.twitch\.tv/oauth2/token})
      .to_return(status: 200, body: { access_token: 'token' }.to_json)
    # Don't actually wait between requests.
    allow(client).to receive(:sleep)
  end

  it 'queries an endpoint with the access token and returns the parsed results' do
    stub_request(:post, 'https://api.igdb.com/v4/games')
      .with(body: 'fields slug;', headers: { 'Client-ID' => 'id', 'Authorization' => 'Bearer token' })
      .to_return(status: 200, body: [{ slug: 'portal' }].to_json)

    expect(client.query('games', 'fields slug;')).to eq([{ 'slug' => 'portal' }])
  end

  it 'authenticates with Twitch only once' do
    stub_request(:post, 'https://api.igdb.com/v4/games').to_return(status: 200, body: '[]')

    2.times { client.query('games', 'fields slug;') }

    expect(a_request(:post, %r{id\.twitch\.tv/oauth2/token})).to have_been_made.once
  end

  it 'spaces requests out to stay within the rate limit' do
    stub_request(:post, 'https://api.igdb.com/v4/games').to_return(status: 200, body: '[]')

    2.times { client.query('games', 'fields slug;') }

    expect(client).to have_received(:sleep).with(a_value_within(IgdbClient::MIN_INTERVAL).of(IgdbClient::MIN_INTERVAL)).once
  end

  it 'retries when rate limited' do
    stub_request(:post, 'https://api.igdb.com/v4/games')
      .to_return({ status: 429, body: 'Too Many Requests' }, { status: 200, body: '[]' })

    expect(client.query('games', 'fields slug;')).to eq([])
  end

  it 'raises on other errors' do
    stub_request(:post, 'https://api.igdb.com/v4/games').to_return(status: 400, body: 'Syntax error')

    expect { client.query('games', 'fields slug;') }.to raise_error(IgdbClient::Error, /400 Syntax error/)
  end

  it "raises when Twitch doesn't return a token" do
    stub_request(:post, %r{id\.twitch\.tv/oauth2/token}).to_return(status: 403, body: '{"message":"invalid client"}')

    expect { client.query('games', 'fields slug;') }.to raise_error(IgdbClient::Error, /Could not authenticate/)
  end
end
