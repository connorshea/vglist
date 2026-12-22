# frozen_string_literal: true

module VglistMcp
  module Tools
    class GetGame < Base
      tool_name 'get_game'
      title 'Get game details'
      description 'Get details about one game: release date, developers, publishers, platforms, genres, engines, series, external IDs, and your library entry for it, if any, including your review (read-only: no tool can change it).'
      input_schema(
        properties: {
          game_id: { type: 'integer', description: 'The vglist game ID, from search_games.' }
        },
        required: ['game_id'],
        additionalProperties: false
      )
      annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      def self.call(server_context:, game_id:)
        user = current_user(server_context)
        game = Game.includes(:developers, :publishers, :platforms, :genres, :engines, :series, :steam_app_ids).find_by(id: game_id)
        return failure("No game with ID #{game_id} exists.") if game.nil?

        game_purchase = user.game_purchases.includes(:game, :platforms, :stores).find_by(game: game)

        success(
          game_summary(game).merge(
            publishers: game.publishers.map(&:name),
            genres: game.genres.map(&:name),
            engines: game.engines.map(&:name),
            series: game.series&.name,
            average_rating: game.avg_rating&.round(1),
            owners: game.game_purchases_count,
            external_ids: {
              steam_app_ids: game.steam_app_ids.map(&:app_id),
              wikidata: game.wikidata_id && "Q#{game.wikidata_id}",
              igdb: game.igdb_id,
              pcgamingwiki: game.pcgamingwiki_id,
              mobygames: game.mobygames_id,
              giantbomb: game.giantbomb_id,
              gog: game.gog_id,
              epic_games_store: game.epic_games_store_id
            }.compact_blank,
            my_library_entry: game_purchase && library_entry(game_purchase, include_review: true)
          )
        )
      end
    end
  end
end
