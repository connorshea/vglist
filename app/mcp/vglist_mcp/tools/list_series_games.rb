# frozen_string_literal: true

module VglistMcp
  module Tools
    class ListSeriesGames < Base
      MAX_LIMIT = 50

      tool_name 'list_series_games'
      title "List a series' games"
      description "List the games in a series, oldest release first (games with no release date last), with their IDs, release dates, developers, platforms, and whether each is already in your library. Paginated: pass next_offset back as offset to get the next page."
      input_schema(
        properties: {
          series_id: { type: 'integer', description: 'The vglist series ID, from search_series.' },
          limit: { type: 'integer', minimum: 1, maximum: MAX_LIMIT, description: "Games per page. Defaults to #{MAX_LIMIT}." },
          offset: { type: 'integer', minimum: 0, maximum: MAX_INTEGER, description: 'How many games to skip, for pagination.' }
        },
        required: ['series_id'],
        additionalProperties: false
      )
      annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      def self.call(server_context:, series_id:, limit: MAX_LIMIT, offset: 0)
        user = current_user(server_context)
        series = Series.find_by(id: series_id)
        return failure("No series with ID #{series_id} exists.") if series.nil?

        total_count = series.games.count
        games = series.games.order(Game.arel_table[:release_date].asc.nulls_last, :name, :id)
        games = games.includes(:developers, :platforms).offset(offset).limit(limit).to_a
        library_game_ids = user.game_purchases.where(game_id: games.map(&:id)).pluck(:game_id).to_set
        next_offset = offset + games.size

        success(
          series: { id: series.id, name: series.name },
          total_count: total_count,
          games: games.map { |game| game_summary(game, library_game_ids: library_game_ids) },
          next_offset: next_offset < total_count ? next_offset : nil
        )
      end
    end
  end
end
