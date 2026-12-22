# frozen_string_literal: true

module VglistMcp
  module Tools
    class SearchGames < Base
      MAX_LIMIT = 25

      tool_name 'search_games'
      title 'Search games'
      description 'Search the vglist game catalog by name. Returns up to 25 matches with their IDs, release dates, developers, platforms, and whether each is already in your library.'
      input_schema(
        properties: {
          query: { type: 'string', minLength: 1, maxLength: 200, description: 'The game name, or part of it.' },
          limit: { type: 'integer', minimum: 1, maximum: MAX_LIMIT, description: "How many results to return. Defaults to #{MAX_LIMIT}." }
        },
        required: ['query'],
        additionalProperties: false
      )
      annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      def self.call(server_context:, query:, limit: MAX_LIMIT)
        user = current_user(server_context)
        games = Game.search(query.strip).limit(limit).includes(:developers, :platforms).to_a
        library_game_ids = user.game_purchases.where(game_id: games.map(&:id)).pluck(:game_id).to_set

        success(games: games.map { |game| game_summary(game, library_game_ids: library_game_ids) })
      end
    end
  end
end
