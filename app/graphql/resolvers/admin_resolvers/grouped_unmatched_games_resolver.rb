# frozen_string_literal: true

module Resolvers::AdminResolvers
  class GroupedUnmatchedGamesResolver < Resolvers::BaseResolver
    type Types::GroupedUnmatchedGameType.connection_type, null: true

    description "List all unmatched game entries."

    argument :search, String, required: false, description: "Only return the entries with a name that contains this text, case-insensitively, or whose external service ID is exactly this text."

    def resolve(search: nil)
      # The view sorts by count alone, so break ties to keep cursor pages stable.
      games = Views::GroupedUnmatchedGame.order(count: :desc, external_service_name: :asc, external_service_id: :asc)
      search = search&.strip
      return games if search.blank?

      # A plain ILIKE over the grouped names. The table is small enough that a
      # sequential scan is fine, so there's no trigram or pg_search index.
      pattern = "%#{ActiveRecord::Base.sanitize_sql_like(search)}%"
      games.where(
        'EXISTS (SELECT 1 FROM unnest(grouped_unmatched_games.names) AS n(name) WHERE n.name ILIKE :pattern) OR grouped_unmatched_games.external_service_id = :search',
        pattern: pattern,
        search: search
      )
    end

    # Allow anyone to access this, there's not really any reason to limit who can see these.
    def authorized?(**_args)
      true
    end
  end
end
