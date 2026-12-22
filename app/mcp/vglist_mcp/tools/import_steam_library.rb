# frozen_string_literal: true

module VglistMcp
  module Tools
    # Runs the same Steam import as Settings › Import, on the user's own
    # connected Steam account. The result never includes anything about the
    # Steam account itself (its username, profile URL, or Steam ID).
    class ImportSteamLibrary < Base
      # Keep the result small: a first import can add thousands of games.
      MAX_LISTED_GAMES = 100

      tool_name 'import_steam_library'
      title 'Import my Steam library'
      description "Import the games from the Steam account connected to your vglist account. Games that aren't in your library yet are added, with their hours played from Steam. By default it also updates hours played on games already in your library to match Steam; pass update_hours_played: false only if the user asked to keep their current hours. The added and updated lists are sorted by hours played, most first, and list at most #{MAX_LISTED_GAMES} games each; updated games include their previous hours played. It fails if the user hasn't connected a Steam account in vglist's settings."
      input_schema(
        properties: {
          update_hours_played: {
            type: 'boolean',
            default: true,
            description: "Whether to overwrite hours played on games already in the library with Steam's playtime. Defaults to true."
          }
        },
        additionalProperties: false
      )
      annotations(read_only_hint: false, destructive_hint: true, idempotent_hint: true, open_world_hint: true)
      # Chat apps that support MCP Apps show the result as a view with covers
      # (Resources::SteamImportView). legacy: also the flat `ui/resourceUri` key.
      meta MCP::Apps.tool_meta(resource_uri: Resources::SteamImportView::RESOURCE_URI, legacy: true)

      def self.call(server_context:, update_hours_played: true)
        user = current_user(server_context)
        return failure("You haven't connected a Steam account. Connect one in vglist's settings under Import, then try again.") if user.external_account.nil?
        return failure("You aren't allowed to import a Steam library.") unless UserPolicy.new(user, user).steam_import?

        result = SteamImportService.new(user: user, update_hours: update_hours_played).call

        unmatched = result.unmatched.sort_by { |game| game.name.to_s.downcase }

        success(
          added_count: result.created.count,
          updated_count: result.updated.count,
          unmatched_count: unmatched.size,
          added_games: listed(result.created).map { |entry| imported_game(entry) },
          updated_games: listed(result.updated).map do |entry|
            imported_game(entry).merge(previous_hours_played: result.previous_hours[entry.id]&.to_f)
          end,
          unmatched_games: unmatched.first(MAX_LISTED_GAMES).map { |game| { name: game.name, steam_app_id: game.steam_id } },
          lists_truncated_to: MAX_LISTED_GAMES
        )
      rescue SteamImportService::AlreadyRunningError
        failure("A Steam import is already running for your account. Wait for it to finish, then check get_my_library instead of starting another one.")
      rescue SteamImportService::NoGamesError
        failure("Couldn't find any games in your Steam library. Make sure your Steam profile and game details are public.")
      rescue SteamImportService::Error
        failure('The Steam API request failed. Try again later.')
      end

      # The most-played games first, and only as many as the result lists,
      # so a big first import doesn't load thousands of covers.
      def self.listed(entries)
        entries.joins(:game)
               .includes(game: AttachmentPreloads::COVER)
               .order(GamePurchase.arel_table[:hours_played].desc.nulls_last, Game.arel_table[:name].lower)
               .limit(MAX_LISTED_GAMES)
      end
      private_class_method :listed

      def self.imported_game(entry)
        {
          id: entry.game.id,
          name: entry.game.name,
          hours_played: entry.hours_played&.to_f,
          url: game_url(entry.game),
          cover: cover(entry.game)
        }
      end
      private_class_method :imported_game
    end
  end
end
