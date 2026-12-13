# frozen_string_literal: true

require 'rails_helper'

RSpec.describe "Game query API", type: :request do
  describe "Query for data on games" do
    let(:user) { create(:confirmed_user) }
    let(:access_token) { JwtService.encode(user) }
    let(:game) { create(:game) }
    let(:game_with_cover) { create(:game_with_cover) }
    let(:game_with_release_date) { create(:game_with_release_date) }
    let(:game_with_steam_app_ids) { create(:game_with_steam_app_id) }
    let(:game_with_wikidata_id) { create(:game, :wikidata_id) }
    let(:game_with_giantbomb_id) { create(:game, :giantbomb_id) }
    let(:game_with_igdb_id) { create(:game, :igdb_id) }
    let(:game_with_mobygames_id) { create(:game, :mobygames_id) }
    let(:game_with_pcgamingwiki_id) { create(:game, :pcgamingwiki_id) }
    let(:game_with_steam_app_id) do
      create(:game) do |game|
        create(:steam_app_id, game: game)
      end
    end
    let(:game_with_epic_games_store_id) { create(:game, :epic_games_store_id) }
    let(:game_with_gog_id) { create(:game, :gog_id) }

    it "returns basic data for game" do
      game
      query_string = <<-GRAPHQL
        query($id: ID!) {
          game(id: $id) {
            id
            name
          }
        }
      GRAPHQL

      result = api_request(query_string, variables: { id: game.id }, token: access_token)

      expect(result.graphql_dig(:game)).to eq(
        {
          id: game.id.to_s,
          name: game.name
        }
      )
    end

    it "returns data for game with steam app id" do
      game_with_steam_app_ids
      query_string = <<-GRAPHQL
        query($id: ID!) {
          game(id: $id) {
            id
            name
            steamAppIds
          }
        }
      GRAPHQL

      result = api_request(query_string, variables: { id: game_with_steam_app_ids.id }, token: access_token)

      expect(result.graphql_dig(:game)).to include(
        id: game_with_steam_app_ids.id.to_s,
        name: game_with_steam_app_ids.name,
        steamAppIds: game_with_steam_app_ids.steam_app_ids.map(&:app_id)
      )
    end

    it "returns cover for game" do
      game_with_cover
      query_string = <<-GRAPHQL
        query($id: ID!) {
          game(id: $id) {
            id
            name
            coverUrl
          }
        }
      GRAPHQL

      cover_variant = game_with_cover.cover.variant(:small).processed

      result = api_request(query_string, variables: { id: game_with_cover.id }, token: access_token)

      expect(result.graphql_dig(:game)).to eq(
        {
          id: game_with_cover.id.to_s,
          name: game_with_cover.name,
          coverUrl: variant_url(cover_variant)
        }
      )
    end

    it "returns the size of the original cover" do
      game_with_cover.cover.blob.analyze
      query_string = <<-GRAPHQL
        query($id: ID!) {
          game(id: $id) {
            coverWidth
            coverHeight
          }
        }
      GRAPHQL

      result = api_request(query_string, variables: { id: game_with_cover.id }, token: access_token)

      blob = game_with_cover.cover.blob.reload
      expect(blob.metadata['width']).to be_a(Integer)
      expect(result.graphql_dig(:game)).to eq(
        {
          coverWidth: blob.metadata['width'],
          coverHeight: blob.metadata['height']
        }
      )
    end

    it "returns a null cover size when the cover hasn't been analyzed or there's no cover" do
      game_with_cover.cover.blob.update!(metadata: { identified: true })
      query_string = <<-GRAPHQL
        query($id: ID!) {
          game(id: $id) {
            coverWidth
            coverHeight
          }
        }
      GRAPHQL

      [game_with_cover, game].each do |g|
        result = api_request(query_string, variables: { id: g.id }, token: access_token)
        expect(result.graphql_dig(:game)).to eq({ coverWidth: nil, coverHeight: nil })
      end
    end

    it "returns other data for game" do
      game_with_release_date
      query_string = <<-GRAPHQL
        query($id: ID!) {
          game(id: $id) {
            id
            name
            releaseDate
          }
        }
      GRAPHQL

      result = api_request(query_string, variables: { id: game_with_release_date.id }, token: access_token)

      expect(result.graphql_dig(:game)).to eq(
        {
          id: game_with_release_date.id.to_s,
          name: game_with_release_date.name,
          releaseDate: game_with_release_date.release_date.strftime("%F")
        }
      )
    end

    it "returns basic data for game when searching by wikidata_id" do
      query_string = <<-GRAPHQL
        query($wikidataId: Int!) {
          game(wikidataId: $wikidataId) {
            id
            name
          }
        }
      GRAPHQL

      result = api_request(query_string, variables: { wikidata_id: game_with_wikidata_id.wikidata_id.to_i }, token: access_token)

      expect(result.graphql_dig(:game)).to eq(
        {
          id: game_with_wikidata_id.id.to_s,
          name: game_with_wikidata_id.name
        }
      )
    end

    it "returns basic data for game when searching by giantbomb_id" do
      query_string = <<-GRAPHQL
        query($giantbombId: String!) {
          game(giantbombId: $giantbombId) {
            id
            name
          }
        }
      GRAPHQL

      result = api_request(query_string, variables: { giantbomb_id: game_with_giantbomb_id.giantbomb_id }, token: access_token)

      expect(result.graphql_dig(:game)).to eq(
        {
          id: game_with_giantbomb_id.id.to_s,
          name: game_with_giantbomb_id.name
        }
      )
    end

    it "returns basic data for game when searching by igdb_id" do
      query_string = <<-GRAPHQL
        query($igdbId: String!) {
          game(igdbId: $igdbId) {
            id
            name
          }
        }
      GRAPHQL

      result = api_request(query_string, variables: { igdb_id: game_with_igdb_id.igdb_id }, token: access_token)

      expect(result.graphql_dig(:game)).to eq(
        {
          id: game_with_igdb_id.id.to_s,
          name: game_with_igdb_id.name
        }
      )
    end

    it "returns basic data for game when searching by mobygames_id" do
      query_string = <<-GRAPHQL
        query($mobygamesId: Int!) {
          game(mobygamesId: $mobygamesId) {
            id
            name
          }
        }
      GRAPHQL

      result = api_request(query_string, variables: { mobygames_id: game_with_mobygames_id.mobygames_id }, token: access_token)

      expect(result.graphql_dig(:game)).to eq(
        {
          id: game_with_mobygames_id.id.to_s,
          name: game_with_mobygames_id.name
        }
      )
    end

    it "returns basic data for game when searching by pcgamingwiki_id" do
      query_string = <<-GRAPHQL
        query($pcgamingwikiId: String!) {
          game(pcgamingwikiId: $pcgamingwikiId) {
            id
            name
          }
        }
      GRAPHQL

      result = api_request(query_string, variables: { pcgamingwiki_id: game_with_pcgamingwiki_id.pcgamingwiki_id }, token: access_token)

      expect(result.graphql_dig(:game)).to eq(
        {
          id: game_with_pcgamingwiki_id.id.to_s,
          name: game_with_pcgamingwiki_id.name
        }
      )
    end

    it "returns basic data for game when searching by steam_app_id" do
      query_string = <<-GRAPHQL
        query($steamAppId: Int!) {
          game(steamAppId: $steamAppId) {
            id
            name
          }
        }
      GRAPHQL

      result = api_request(query_string, variables: { steam_app_id: game_with_steam_app_id.steam_app_ids.first.app_id.to_i }, token: access_token)

      expect(result.graphql_dig(:game)).to eq(
        {
          id: game_with_steam_app_id.id.to_s,
          name: game_with_steam_app_id.name
        }
      )
    end

    it "returns basic data for game when searching by epic_games_store_id" do
      query_string = <<-GRAPHQL
        query($epicGamesStoreId: String!) {
          game(epicGamesStoreId: $epicGamesStoreId) {
            id
            name
          }
        }
      GRAPHQL

      result = api_request(query_string, variables: { epic_games_store_id: game_with_epic_games_store_id.epic_games_store_id }, token: access_token)

      expect(result.graphql_dig(:game)).to eq(
        {
          id: game_with_epic_games_store_id.id.to_s,
          name: game_with_epic_games_store_id.name
        }
      )
    end

    it "returns basic data for game when searching by gog_id" do
      query_string = <<-GRAPHQL
        query($gogId: String!) {
          game(gogId: $gogId) {
            id
            name
          }
        }
      GRAPHQL

      result = api_request(query_string, variables: { gog_id: game_with_gog_id.gog_id }, token: access_token)

      expect(result.graphql_dig(:game)).to eq(
        {
          id: game_with_gog_id.id.to_s,
          name: game_with_gog_id.name
        }
      )
    end

    it "loads the game and its cover in one query" do
      game_with_cover.cover.variant(:small).processed
      query_string = <<-GRAPHQL
        query($id: ID!) {
          game(id: $id) {
            coverUrl
          }
        }
      GRAPHQL

      queries = []
      callback = ->(*, payload) { queries << payload[:sql] unless payload[:name] == 'SCHEMA' }
      result = ActiveSupport::Notifications.subscribed(callback, 'sql.active_record') do
        api_request(query_string, variables: { id: game_with_cover.id }, token: access_token)
      end

      expect(result.graphql_dig(:game, :coverUrl)).to be_present
      expect(queries.grep(/active_storage|FROM "games"/).size).to eq(1)
    end

    it "loads the game and its cover size in one query" do
      game_with_cover.cover.blob.analyze
      query_string = <<-GRAPHQL
        query($id: ID!) {
          game(id: $id) {
            coverWidth
            coverHeight
          }
        }
      GRAPHQL

      queries = []
      callback = ->(*, payload) { queries << payload[:sql] unless payload[:name] == 'SCHEMA' }
      result = ActiveSupport::Notifications.subscribed(callback, 'sql.active_record') do
        api_request(query_string, variables: { id: game_with_cover.id }, token: access_token)
      end

      expect(result.graphql_dig(:game, :coverWidth)).to be_present
      expect(queries.grep(/active_storage|FROM "games"/).size).to eq(1)
    end

    it "finds a game by Steam App ID with its cover" do
      game_with_steam_app_id.cover.attach(io: Rails.root.join('spec/factories/images/crysis.jpg').open, filename: 'crysis.jpg')
      query_string = <<-GRAPHQL
        query($steamAppId: Int!) {
          game(steamAppId: $steamAppId) {
            id
            coverUrl
          }
        }
      GRAPHQL

      result = api_request(query_string, variables: { steam_app_id: game_with_steam_app_id.steam_app_ids.first.app_id }, token: access_token)

      expect(result.graphql_dig(:game, :id)).to eq(game_with_steam_app_id.id.to_s)
      expect(result.graphql_dig(:game, :coverUrl)).to be_present
    end

    it "returns null rather than an arbitrary game for an explicit null ID" do
      game_with_wikidata_id
      game
      query_string = <<-GRAPHQL
        query {
          game(wikidataId: null) {
            id
          }
        }
      GRAPHQL

      result = api_request(query_string, token: access_token)

      expect(result.graphql_dig(:game)).to be_nil
    end

    it "returns an error if the query uses both an id and giantbomb_id" do
      query_string = <<-GRAPHQL
        query($id: ID!, $giantbombId: String!) {
          game(id: $id, giantbombId: $giantbombId) {
            id
            name
          }
        }
      GRAPHQL

      result = api_request(query_string, variables: { id: game_with_giantbomb_id.id, giantbomb_id: game_with_giantbomb_id.giantbomb_id }, token: access_token)

      expect(result.graphql_dig(:game)).to be_nil
      expect(result.to_h["errors"].first['message']).to eq('Cannot provide more than one argument to game at a time.')
    end

    context 'with favoriters' do
      let!(:favorite_game) { create(:favorite_game, game: game) }

      it "returns user data for the game when they've favorited the game" do
        query_string = <<-GRAPHQL
          query($id: ID!) {
            game(id: $id) {
              favoriters {
                nodes {
                  id
                  username
                }
              }
            }
          }
        GRAPHQL

        result = api_request(query_string, variables: { id: game.id }, token: access_token)
        expect(result.graphql_dig(:game, :favoriters, :nodes)).to include(
          {
            id: favorite_game.user.id.to_s,
            username: favorite_game.user.username
          }
        )
      end
    end

    context 'with owners and favoriters that the current user cannot see' do
      let(:private_user) { create(:private_user) }
      let(:banned_user) { create(:banned_user) }
      let(:admin) { create(:confirmed_admin) }
      let(:admin_access_token) { JwtService.encode(admin) }
      let(:query_string) do
        <<-GRAPHQL
          query($id: ID!) {
            game(id: $id) {
              owners { totalCount nodes { id } }
              favoriters { totalCount nodes { id } }
            }
          }
        GRAPHQL
      end

      before(:each) do
        [private_user, banned_user, user].each do |u|
          create(:game_purchase, user: u, game: game)
          create(:favorite_game, user: u, game: game)
        end
      end

      it "hides private and banned users from the owners and favoriters connections" do
        result = api_request(query_string, variables: { id: game.id }, token: access_token)

        expect(result.graphql_dig(:game, :owners)).to eq(
          { totalCount: 1, nodes: [{ id: user.id.to_s }] }
        )
        expect(result.graphql_dig(:game, :favoriters)).to eq(
          { totalCount: 1, nodes: [{ id: user.id.to_s }] }
        )
      end

      it "hides them from admins too, since these connections aren't viewer-specific" do
        result = api_request(query_string, variables: { id: game.id }, token: admin_access_token)

        expect(result.graphql_dig(:game, :owners, :total_count)).to eq(1)
        expect(result.graphql_dig(:game, :favoriters, :total_count)).to eq(1)
      end
    end

    context 'with the current user having favorited the game' do
      let(:favorite_game) { create(:favorite_game, game: game, user: user) }
      let(:query_string) do
        <<-GRAPHQL
          query($id: ID!) {
            game(id: $id) {
              isFavorited
            }
          }
        GRAPHQL
      end

      it "returns that the user has favorited the game" do
        favorite_game

        result = api_request(query_string, variables: { id: game.id }, token: access_token)
        expect(result.graphql_dig(:game)).to include(
          {
            isFavorited: true
          }
        )
      end

      it "returns that the user has not favorited the game" do
        result = api_request(query_string, variables: { id: game.id }, token: access_token)
        expect(result.graphql_dig(:game)).to include(
          {
            isFavorited: false
          }
        )
      end
    end

    context 'with the current user having added the game to their library' do
      let(:game_purchase) { create(:game_purchase, game: game, user: user) }
      let(:query_string) do
        <<-GRAPHQL
          query($id: ID!) {
            game(id: $id) {
              isInLibrary
              gamePurchaseId
            }
          }
        GRAPHQL
      end

      it "returns that the user has added the game to their library" do
        game_purchase

        result = api_request(query_string, variables: { id: game.id }, token: access_token)
        expect(result.graphql_dig(:game)).to include(
          {
            isInLibrary: true,
            gamePurchaseId: game_purchase.id.to_s
          }
        )
      end
    end

    context 'when getting the count of ratings' do
      let(:game_purchases) { create_list(:game_purchase, 3, game: game, rating: rand(100)) }
      let(:query_string) do
        <<-GRAPHQL
          query($id: ID!) {
            game(id: $id) {
              avgRating
              ratingCount
            }
          }
        GRAPHQL
      end

      it 'returns the number of ratings' do
        game_purchases
        result = api_request(query_string, variables: { id: game.id }, token: access_token)
        expect(result.graphql_dig(:game)).to include(
          {
            avgRating: be_a(Float),
            ratingCount: 3
          }
        )
      end

      it 'returns zero ratings when none exist' do
        result = api_request(query_string, variables: { id: game.id }, token: access_token)
        expect(result.graphql_dig(:game)).to include(
          {
            avgRating: nil,
            ratingCount: 0
          }
        )
      end
    end
  end
end
