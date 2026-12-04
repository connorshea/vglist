# frozen_string_literal: true

module Resolvers
  module SiteStatisticResolvers
    class LiveResolver < Resolvers::BaseResolver
      type Types::LiveSiteStatisticType, null: false

      description "Current statistics for all records on the site, for use on the admin dashboard. **Only available to admins.**"

      def resolve
        {
          users: User.count,
          games: Game.count,
          platforms: Platform.count,
          series: Series.count,
          engines: Engine.count,
          companies: Company.count,
          genres: Genre.count,
          stores: Store.count,
          events: Views::NewEvent.count,
          game_purchases: GamePurchase.count,
          relationships: Relationship.count,
          games_with_covers: Game.joins(:cover_attachment).count,
          games_with_release_dates: Game.where.not(release_date: nil).count,
          games_with_developers: Game.joins(:game_developers).distinct.count,
          games_with_publishers: Game.joins(:game_publishers).distinct.count,
          games_with_genres: Game.joins(:game_genres).distinct.count,
          games_with_engines: Game.joins(:game_engines).distinct.count,
          games_with_platforms: Game.joins(:game_platforms).distinct.count,
          banned_users: User.where(banned: true).count,
          unmatched_games: UnmatchedGame.count,

          mobygames_ids: Game.where.not(mobygames_id: nil).count,
          pcgamingwiki_ids: Game.where.not(pcgamingwiki_id: nil).count,
          wikidata_ids: Game.where.not(wikidata_id: nil).count,
          giantbomb_ids: Game.where.not(giantbomb_id: nil).count,
          steam_app_ids: Game.joins(:steam_app_ids).distinct.count,
          epic_games_store_ids: Game.where.not(epic_games_store_id: nil).count,
          gog_ids: Game.where.not(gog_id: nil).count,
          igdb_ids: Game.where.not(igdb_id: nil).count,

          company_versions: Versions::CompanyVersion.count,
          game_versions: Versions::GameVersion.count,
          genre_versions: Versions::GenreVersion.count,
          engine_versions: Versions::EngineVersion.count,
          platform_versions: Versions::PlatformVersion.count,
          series_versions: Versions::SeriesVersion.count
        }
      end

      def authorized?
        raise GraphQL::ExecutionError, "Viewing site statistics is only available to admins." unless AdminPolicy.new(@context[:current_user], nil).statistics?

        true
      end
    end
  end
end
