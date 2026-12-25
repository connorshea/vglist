# frozen_string_literal: true

require 'rails_helper'

RSpec.describe SteamImportService, type: :service do
  let(:response) do
    {
      'response': {
        'game_count': 1,
        'games': [
          {
            'appid': 10,
            'name': "Counter-Strike",
            'playtime_forever': 455,
            'img_icon_url': "6b0312cda02f5f777efa2f3318c307ff9acafbb5",
            'playtime_windows_forever': 2,
            'playtime_mac_forever': 0,
            'playtime_linux_forever': 0,
            'playtime_deck_forever': 0,
            'rtime_last_played': 1_695_786_469,
            'content_descriptorids': [
              2,
              5
            ],
            'playtime_disconnected': 0
          }
        ]
      }
    }
  end

  # Ensure we don't use a real Steam Web API Key in these tests.
  around(:each) do |example|
    with_environment('STEAM_WEB_API_KEY' => 'foo') do
      example.run
    end
  end

  before(:each) do
    stub_request(:get, /api\.steampowered\.com/).to_return(
      status: 200,
      body: response.to_json,
      headers: {}
    )
  end

  describe "importing games from Steam" do
    let!(:game_a) { create(:game) }
    let!(:steam_app_id) { create(:steam_app_id, app_id: 10, game: game_a) } # rubocop:disable RSpec/LetSetup
    let(:user) { create(:user, :external_account) }

    it 'works with update_hours false' do
      expect { SteamImportService.new(user: user, update_hours: false).call }.to change(GamePurchase, :count).by(1)
    end

    it 'works with update_hours true' do
      expect { SteamImportService.new(user: user, update_hours: true).call }.to change(GamePurchase, :count).by(1)
    end

    context 'when some games are not in the vglist database' do
      let(:response) do
        {
          'response': {
            'game_count': 3,
            'games': [
              { 'appid': 10, 'name': "Counter-Strike", 'playtime_forever': 455, 'img_icon_url': "abc123" },
              { 'appid': 20, 'name': "Team Fortress Classic", 'playtime_forever': 10, 'img_icon_url': "def456" },
              { 'appid': 30, 'name': "Day of Defeat", 'playtime_forever': 0, 'img_icon_url': "ghi789" }
            ]
          }
        }
      end

      it 'returns the unmatched games' do
        result = SteamImportService.new(user: user, update_hours: false).call

        expect(result.unmatched.map(&:steam_id)).to contain_exactly(20, 30)
        expect(result.unmatched.map(&:name)).to contain_exactly("Team Fortress Classic", "Day of Defeat")
      end

      it 'excludes blocklisted games from the unmatched games' do
        create(:steam_blocklist, steam_app_id: 20)

        result = SteamImportService.new(user: user, update_hours: false).call

        expect(result.unmatched.map(&:steam_id)).to contain_exactly(30)
      end
    end

    context 'when updating hours played' do
      let(:response) do
        {
          'response': {
            'game_count': 1,
            'games': [
              { 'appid': 10, 'name': "Counter-Strike", 'playtime_forever': 455, 'img_icon_url': "abc123" }
            ]
          }
        }
      end

      it 'does not report a game as updated when its hours played have not changed' do
        SteamImportService.new(user: user, update_hours: true).call

        result = SteamImportService.new(user: user, update_hours: true).call

        expect(result.updated).to be_empty
      end

      it 'updates the hours played when they have changed' do
        create(:game_purchase, user: user, game: game_a, hours_played: 1.0)

        result = SteamImportService.new(user: user, update_hours: true).call

        expect(result.updated.map(&:game_id)).to contain_exactly(game_a.id)
        expect(GamePurchase.find_by(user: user, game: game_a).hours_played).to eq(7.6)
      end

      it 'reports the hours played each updated entry had before the import' do
        game_purchase = create(:game_purchase, user: user, game: game_a, hours_played: 1.0)

        result = SteamImportService.new(user: user, update_hours: true).call

        expect(result.previous_hours).to eq(game_purchase.id => 1.0)
      end

      it 'updates the hours played even if an unrelated field on the library entry is invalid' do
        game_purchase = create(:game_purchase, user: user, game: game_a, hours_played: 1.0)
        # Rows saved before a validation was added can fail it now.
        game_purchase.update_columns(start_date: Date.new(2020, 2, 1), completion_date: Date.new(2020, 1, 1)) # rubocop:disable Rails/SkipsModelValidations

        first_result = SteamImportService.new(user: user, update_hours: true).call
        second_result = SteamImportService.new(user: user, update_hours: true).call

        expect(game_purchase.reload.hours_played).to eq(7.6)
        expect(first_result.updated.map(&:game_id)).to contain_exactly(game_a.id)
        expect(second_result.updated).to be_empty
      end
    end

    context 'when one vglist game has more than one Steam App ID in the library' do
      let!(:other_steam_app_id) { create(:steam_app_id, app_id: 20, game: game_a) } # rubocop:disable RSpec/LetSetup
      let(:response) do
        {
          'response': {
            'game_count': 2,
            'games': [
              { 'appid': 10, 'name': "Counter-Strike", 'playtime_forever': 455, 'img_icon_url': "abc123" },
              { 'appid': 20, 'name': "Counter-Strike (Beta)", 'playtime_forever': 30, 'img_icon_url': "def456" }
            ]
          }
        }
      end

      it 'adds the game once, with the hours played summed across the Steam apps' do
        result = SteamImportService.new(user: user, update_hours: true).call

        expect(result.created.map(&:game_id)).to contain_exactly(game_a.id)
        expect(result.updated).to be_empty
        expect(GamePurchase.find_by(user: user, game: game_a).hours_played).to eq(8.1)
      end

      it 'does not report the game as updated on every import' do
        SteamImportService.new(user: user, update_hours: true).call

        result = SteamImportService.new(user: user, update_hours: true).call

        expect(result.updated).to be_empty
        expect(GamePurchase.find_by(user: user, game: game_a).hours_played).to eq(8.1)
      end
    end
  end

  describe "when another import for the same user is running" do
    let(:user) { create(:user, :external_account) }

    # The lock is per database session, so hold it from a separate session,
    # as a concurrent request would. Not from the pool: transactional tests
    # pin every checkout to the test's own connection.
    def with_lock_held_elsewhere(user_id)
      config = ActiveRecord::Base.connection_db_config.configuration_hash
      other_session = PG.connect(
        host: config[:host], port: config[:port], dbname: config[:database],
        user: config[:username], password: config[:password]
      )
      other_session.exec_params('SELECT pg_advisory_lock($1, $2)', [SteamImportService::LOCK_KEY, user_id])
      yield
    ensure
      other_session&.close
    end

    it "raises AlreadyRunningError without calling Steam", :aggregate_failures do
      with_lock_held_elsewhere(user.id) do
        expect { SteamImportService.new(user: user).call }.to raise_error(SteamImportService::AlreadyRunningError)
      end
      expect(a_request(:get, /api\.steampowered\.com/)).not_to have_been_made
    end

    it "doesn't block imports for other users" do
      with_lock_held_elsewhere(user.id + 1) do
        expect { SteamImportService.new(user: user).call }.not_to raise_error
      end
    end

    it "releases the lock when the import finishes or fails" do
      stub_request(:get, /api\.steampowered\.com/).to_return(status: 500)

      expect { SteamImportService.new(user: user).call }.to raise_error(SteamImportService::Error, 'Steam API Request failed.')
      expect(ActiveRecord::Base.connection.select_value("SELECT count(*) FROM pg_locks WHERE locktype = 'advisory' AND pid = pg_backend_pid()")).to eq(0)
    end

    it "releases the lock after a second import on the same connection with nothing to change" do
      create(:steam_app_id, app_id: 10, game: create(:game))

      2.times { SteamImportService.new(user: user).call }

      count = ActiveRecord::Base.connection.uncached do
        ActiveRecord::Base.connection.select_value("SELECT count(*) FROM pg_locks WHERE locktype = 'advisory' AND pid = pg_backend_pid()")
      end
      expect(count).to eq(0)
    end
  end

  describe "when the Steam API times out" do
    let(:user) { create(:user, :external_account) }

    it 'raises a SteamImportService::Error' do
      stub_request(:get, /api\.steampowered\.com/).to_timeout

      expect { SteamImportService.new(user: user).call }
        .to raise_error(SteamImportService::Error, 'Steam API Request timed out.')
    end
  end
end
