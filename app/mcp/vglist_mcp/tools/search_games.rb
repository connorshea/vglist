# frozen_string_literal: true

module VglistMcp
  module Tools
    class SearchGames < Base
      MAX_LIMIT = 25

      # A Wikidata item ID, with or without its "Q" (e.g. "Q12345" or "12345").
      WIKIDATA_ID_PATTERN = /\A[Qq]?([1-9]\d{0,17})\z/

      tool_name 'search_games'
      title 'Search games'
      description 'Search the vglist game catalog by name, Steam app ID, or Wikidata ID (give exactly one), optionally only games on a platform or released in a year. Returns up to 25 matches with their IDs, release dates, developers, platforms, and whether each is already in your library.'
      input_schema(
        properties: {
          query: { type: 'string', minLength: 1, maxLength: 200, description: 'The game name, or part of it.' },
          steam_app_id: {
            type: 'integer',
            minimum: 1,
            maximum: MAX_INTEGER,
            description: 'Find the game with this Steam app ID, the number in its store URL (store.steampowered.com/app/<id>). Use instead of query.'
          },
          wikidata_id: {
            type: 'string',
            pattern: '^[Qq]?[1-9][0-9]{0,17}$',
            description: 'Find the game with this Wikidata item ID, such as "Q12345". Use instead of query.'
          },
          platform_id: { type: 'integer', description: 'Only games released on this platform, from list_platforms_and_stores. Only pass one if the user named a platform.' },
          release_year: { type: 'integer', minimum: 1950, maximum: 2100, description: 'Only games first released in this year. Only pass one if the user gave a year.' },
          limit: { type: 'integer', minimum: 1, maximum: MAX_LIMIT, description: "How many results to return. Defaults to #{MAX_LIMIT}." }
        },
        additionalProperties: false
      )
      annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      def self.call(server_context:, query: nil, steam_app_id: nil, wikidata_id: nil, platform_id: nil, release_year: nil, limit: MAX_LIMIT)
        user = current_user(server_context)
        return failure('Give exactly one of query, steam_app_id, or wikidata_id.') if [query, steam_app_id, wikidata_id].compact.size != 1
        return failure("No platform with ID #{platform_id} exists.") if platform_id && !Platform.exists?(platform_id)

        games = if steam_app_id
                  Game.where(id: SteamAppId.where(app_id: steam_app_id).select(:game_id)).order(:id)
                elsif wikidata_id
                  match = WIKIDATA_ID_PATTERN.match(wikidata_id.strip)
                  return failure('wikidata_id must look like "Q12345".') if match.nil?

                  Game.where(wikidata_id: match[1].to_i)
                else
                  Game.search(query.strip)
                end
        games = games.where(id: GamePlatform.where(platform_id: platform_id).select(:game_id)) if platform_id
        games = games.by_year(release_year) if release_year
        games = games.limit(limit).includes(:developers, :platforms).to_a
        library_game_ids = user.game_purchases.where(game_id: games.map(&:id)).pluck(:game_id).to_set

        success(games: games.map { |game| game_summary(game, library_game_ids: library_game_ids) })
      end
    end
  end
end
