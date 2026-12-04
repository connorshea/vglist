# frozen_string_literal: true

require 'rails_helper'

RSpec.describe "Live Statistics API", type: :request do
  describe "Query for data on current live statistics" do
    context 'when signed in as an admin' do
      let(:user) { create(:confirmed_admin) }
      let(:access_token) { JwtService.encode(user) }
      let(:game) { create(:game_with_everything) }

      it "returns basic data for live statistics" do
        query_string = <<-GRAPHQL
          query {
            liveStatistics {
              users
              games
              platforms
            }
          }
        GRAPHQL

        result = api_request(query_string, token: access_token)

        expect(result.graphql_dig(:live_statistics)).to eq(
          {
            users: 1,
            games: 0,
            platforms: 0
          }
        )
      end

      it "returns all data for live statistics" do
        game
        query_string = <<-GRAPHQL
          query {
            liveStatistics {
              users
              games
              platforms
              series
              engines
              companies
              genres
              stores
              events
              gamePurchases
              relationships
              gamesWithCovers
              gamesWithReleaseDates
              gamesWithDevelopers
              gamesWithPublishers
              gamesWithGenres
              gamesWithEngines
              gamesWithPlatforms
              bannedUsers
              mobygamesIds
              pcgamingwikiIds
              wikidataIds
              giantbombIds
              steamAppIds
              epicGamesStoreIds
              gogIds
              igdbIds
              companyVersions
              gameVersions
              genreVersions
              engineVersions
              platformVersions
              seriesVersions
            }
          }
        GRAPHQL

        result = api_request(query_string, token: access_token)

        expect(result.graphql_dig(:live_statistics)).to eq(
          {
            users: 1,
            games: 1,
            platforms: 1,
            series: 1,
            engines: 1,
            companies: 2,
            genres: 1,
            stores: 0,
            events: 1,
            gamePurchases: 0,
            relationships: 0,
            gamesWithCovers: 1,
            gamesWithReleaseDates: 1,
            gamesWithDevelopers: 1,
            gamesWithPublishers: 1,
            gamesWithGenres: 1,
            gamesWithEngines: 1,
            gamesWithPlatforms: 1,
            bannedUsers: 0,
            mobygamesIds: 1,
            pcgamingwikiIds: 1,
            wikidataIds: 1,
            giantbombIds: 1,
            steamAppIds: 1,
            epicGamesStoreIds: 1,
            gogIds: 1,
            igdbIds: 1,
            companyVersions: 0,
            gameVersions: 0,
            genreVersions: 0,
            engineVersions: 0,
            platformVersions: 0,
            seriesVersions: 0
          }
        )
      end

      it "counts a game with several Steam App IDs once" do
        game = create(:game_with_steam_app_id)
        create(:steam_app_id, game: game)
        create(:game)

        query_string = <<-GRAPHQL
          query {
            liveStatistics {
              games
              steamAppIds
            }
          }
        GRAPHQL

        result = api_request(query_string, token: access_token)

        expect(result.graphql_dig(:live_statistics)).to eq({ games: 2, steamAppIds: 1 })
      end

      it "counts each game once in the game detail coverage counts" do
        game = create(:game)
        create_list(:game_developer, 2, game: game)
        create_list(:game_genre, 2, game: game)
        create_list(:game_platform, 2, game: game)
        create(:game_publisher, game: game)
        create(:game_engine, game: game)
        other_game = create(:game)
        create(:game_publisher, game: other_game)
        create(:game_platform, game: other_game)
        create(:game)

        query_string = <<-GRAPHQL
          query {
            liveStatistics {
              games
              gamesWithDevelopers
              gamesWithPublishers
              gamesWithGenres
              gamesWithEngines
              gamesWithPlatforms
            }
          }
        GRAPHQL

        result = api_request(query_string, token: access_token)

        expect(result.graphql_dig(:live_statistics)).to eq(
          {
            games: 3,
            gamesWithDevelopers: 1,
            gamesWithPublishers: 2,
            gamesWithGenres: 1,
            gamesWithEngines: 1,
            gamesWithPlatforms: 2
          }
        )
      end
    end

    context 'when signed in as a normal user' do
      let(:user) { create(:confirmed_user) }
      let(:access_token) { JwtService.encode(user) }

      it "returns a permissions error for statistics" do
        query_string = <<-GRAPHQL
          query {
            liveStatistics {
              games
            }
          }
        GRAPHQL

        result = api_request(query_string, token: access_token)

        expect(api_result_errors(result)).to include('Viewing site statistics is only available to admins.')
        expect(result.graphql_dig(:live_statistics)).to be_nil
      end
    end
  end
end
