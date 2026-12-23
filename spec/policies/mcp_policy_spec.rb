# frozen_string_literal: true

require 'rails_helper'

RSpec.describe McpPolicy, type: :policy do
  subject(:mcp_policy) { described_class.new(user, nil) }

  context 'when signed out' do
    let(:user) { nil }

    it { should forbid_action(:use) }
  end

  context 'when a member' do
    let(:user) { create(:confirmed_user) }

    it { should permit_action(:use) }
  end

  context 'when a moderator' do
    let(:user) { create(:confirmed_moderator) }

    it { should permit_action(:use) }
  end

  context 'when an admin' do
    let(:user) { create(:confirmed_admin) }

    it { should permit_action(:use) }
  end

  context 'when unconfirmed' do
    let(:user) { create(:user) }

    it { should forbid_action(:use) }
  end

  context 'when a banned member' do
    let(:user) { create(:confirmed_user, banned: true) }

    it { should forbid_action(:use) }
  end
end
