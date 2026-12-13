# frozen_string_literal: true

require 'rails_helper'

RSpec.describe IgdbCoverFetcher, type: :service do
  let(:original_url) { 'https://images.igdb.com/igdb/image/upload/t_original/co2lc8.jpg' }
  let(:fallback_url) { 'https://images.igdb.com/igdb/image/upload/t_1080p/co2lc8.jpg' }
  let(:headers) { { 'Content-Type' => 'image/jpeg' } }

  before(:each) do
    allow(Addrinfo).to receive(:getaddrinfo).and_return([Addrinfo.ip('93.184.216.34')])
  end

  it 'downloads the original when it is small enough' do
    stub_request(:get, original_url).to_return(status: 200, body: 'original', headers: headers)
    fallback = stub_request(:get, fallback_url)

    image = described_class.fetch(original_url)

    expect(image.io.read).to eq('original')
    expect(fallback).not_to have_been_requested
  end

  it 'falls back to 1080p when the original is too big to be a cover' do
    stub_request(:get, original_url).to_return(status: 200, body: 'a' * Game::MAX_COVER_SIZE, headers: headers)
    stub_request(:get, fallback_url).to_return(status: 200, body: '1080p', headers: headers)

    expect(described_class.fetch(original_url).io.read).to eq('1080p')
  end

  it 'falls back to 1080p when the original is over the download cap' do
    stub_request(:get, original_url)
      .to_return(status: 200, body: '', headers: headers.merge('Content-Length' => (RemoteImageFetcher::MAX_SIZE + 1).to_s))
    stub_request(:get, fallback_url).to_return(status: 200, body: '1080p', headers: headers)

    expect(described_class.fetch(original_url).io.read).to eq('1080p')
  end

  it 'does not fall back for other errors' do
    stub_request(:get, original_url).to_return(status: 404)
    fallback = stub_request(:get, fallback_url)

    expect { described_class.fetch(original_url) }.to raise_error(RemoteImageFetcher::Error)
    expect(fallback).not_to have_been_requested
  end

  it 'downloads a URL that is not the original size as is' do
    stub_request(:get, fallback_url).to_return(status: 200, body: '1080p', headers: headers)

    expect(described_class.fetch(fallback_url).io.read).to eq('1080p')
  end
end
