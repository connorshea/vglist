# frozen_string_literal: true

require 'rails_helper'

RSpec.describe McpGrant, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  let(:user) { create(:user) }
  let(:verifier) { SecureRandom.urlsafe_base64(48) }
  let(:challenge) { Base64.urlsafe_encode64(OpenSSL::Digest::SHA256.digest(verifier), padding: false) }

  def create_grant
    described_class.create_with_code!(
      user: user,
      client_id: 'https://claude.ai/oauth/mcp-oauth-client-metadata',
      redirect_uri: 'https://claude.ai/api/mcp/auth_callback',
      code_challenge: challenge,
      scope: 'library'
    )
  end

  it { should belong_to(:user) }

  describe '.create_with_code! and .consume_code' do
    it 'stores only a digest of the code' do
      grant, code = create_grant
      expect(code).to start_with('vglc_')
      expect(grant.authorization_code_digest).to eq(described_class.digest(code))
    end

    it 'redeems a code once' do
      grant, code = create_grant
      expect(described_class.consume_code(code)).to eq(grant)
      expect(described_class.consume_code(code)).to be_nil
    end

    it 'rejects an expired code' do
      _grant, code = create_grant
      travel 2.minutes do
        expect(described_class.consume_code(code)).to be_nil
      end
    end

    it 'cleans up expired, unredeemed codes from earlier attempts' do
      create_grant
      travel 2.minutes do
        expect { create_grant }.not_to change(described_class, :count)
      end
    end

    it 'cleans up codes that were tried after they expired' do
      _grant, code = create_grant
      travel 2.minutes do
        described_class.consume_code(code)
        expect { create_grant }.not_to change(described_class, :count)
      end
    end

    it 'cleans up connections whose refresh token expired' do
      grant, code = create_grant
      described_class.consume_code(code)
      grant.issue_tokens!
      travel McpGrant::REFRESH_TOKEN_LIFETIME + 1.day do
        create_grant
        expect(described_class.exists?(grant.id)).to be(false)
      end
    end

    it 'keeps connections that can still refresh' do
      grant, code = create_grant
      described_class.consume_code(code)
      grant.issue_tokens!
      travel 2.days do
        create_grant
        expect(described_class.exists?(grant.id)).to be(true)
      end
    end
  end

  describe '#valid_code_verifier?' do
    it 'checks the PKCE S256 challenge' do
      grant, = create_grant
      expect(grant.valid_code_verifier?(verifier)).to be(true)
      expect(grant.valid_code_verifier?('wrong')).to be(false)
      expect(grant.valid_code_verifier?(nil)).to be(false)
    end
  end

  describe '#issue_tokens! and token lookups' do
    it 'issues tokens that can be looked up' do
      grant, = create_grant
      tokens = grant.issue_tokens!

      expect(described_class.for_access_token(tokens[:access_token])).to eq(grant)
      expect(described_class.for_refresh_token(tokens[:refresh_token])).to eq([grant, :ok])
      expect(described_class.connected).to include(grant)
    end

    it 'expires access tokens after an hour' do
      grant, = create_grant
      tokens = grant.issue_tokens!
      travel 61.minutes do
        expect(described_class.for_access_token(tokens[:access_token])).to be_nil
      end
    end

    it 'rotates refresh tokens and revokes the grant when an old one is reused' do
      grant, = create_grant
      old_tokens = grant.issue_tokens!
      new_tokens = grant.issue_tokens!

      expect(described_class.for_refresh_token(old_tokens[:refresh_token])).to eq([nil, :reused])
      expect(described_class.for_refresh_token(new_tokens[:refresh_token])).to eq([nil, :invalid])
    end

    it 'revokes the grant when a refresh token from several rotations ago is reused' do
      grant, = create_grant
      oldest_tokens = grant.issue_tokens!
      latest_tokens = 3.times.reduce(oldest_tokens) do |tokens, _|
        described_class.for_refresh_token(tokens[:refresh_token]).first.issue_tokens!
      end

      expect(described_class.for_refresh_token(oldest_tokens[:refresh_token])).to eq([nil, :reused])
      expect(described_class.for_access_token(latest_tokens[:access_token])).to be_nil
    end

    it 'rejects an expired refresh token' do
      grant, = create_grant
      tokens = grant.issue_tokens!
      travel 31.days do
        expect(described_class.for_refresh_token(tokens[:refresh_token])).to eq([nil, :invalid])
      end
    end

    it 'invalidates the previous access token on rotation' do
      grant, = create_grant
      old_tokens = grant.issue_tokens!
      grant.issue_tokens!
      expect(described_class.for_access_token(old_tokens[:access_token])).to be_nil
    end

    it 'rejects tokens with the wrong prefix' do
      grant, = create_grant
      tokens = grant.issue_tokens!
      expect(described_class.for_access_token(tokens[:refresh_token])).to be_nil
      expect(described_class.for_refresh_token(tokens[:access_token])).to eq([nil, :invalid])
    end
  end

  describe '#client_name' do
    it 'names claude.ai clients Claude' do
      expect(build(:mcp_grant).client_name).to eq('Claude')
    end

    it 'names chatgpt.com clients ChatGPT' do
      expect(build(:mcp_grant, client_id: 'https://chatgpt.com/oauth/client.json').client_name).to eq('ChatGPT')
    end
  end
end
