# frozen_string_literal: true

class Statistic < ApplicationRecord
  STATISTICS = [
    :users,
    :games,
    :platforms,
    :series,
    :engines,
    :companies,
    :genres,
    :stores,
    :events,
    :game_purchases,
    :relationships,
    :games_with_covers,
    :games_with_release_dates,
    :games_with_developers,
    :games_with_publishers,
    :games_with_genres,
    :games_with_engines,
    :games_with_platforms,
    :banned_users,
    :mobygames_ids,
    :pcgamingwiki_ids,
    :wikidata_ids,
    :giantbomb_ids,
    :steam_app_ids,
    :epic_games_store_ids,
    :gog_ids,
    :igdb_ids,
    :company_versions,
    :game_versions,
    :genre_versions,
    :engine_versions,
    :platform_versions,
    :series_versions,
    :unmatched_games
  ].freeze

  validates(*STATISTICS, numericality: true)
end
