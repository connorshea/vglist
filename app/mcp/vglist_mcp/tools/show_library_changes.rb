# frozen_string_literal: true

module VglistMcp
  module Tools
    # Shows the library entries the assistant just added or changed, linked
    # to an MCP Apps view (Resources::LibraryChangesView) that renders each
    # one with its cover and every detail of the entry. It takes every game
    # from a batch of edits at once, so adding a shelf of games shows one
    # view instead of one per game; the editing tools themselves link no view.
    class ShowLibraryChanges < Base
      MAX_GAMES = 50

      tool_name 'show_library_changes'
      title 'Show the games I added or updated'
      description "Show the user the games you just added to or updated in their vglist library, as an interactive view with each game's cover and library details (status, rating, hours, replays, dates, platforms, stores) in chat apps that support it. Call it once after you've finished a set of add_game_to_library and update_library_entry calls, with every game you added in added_game_ids and every game you updated in updated_game_ids; never call it after each edit. Use show_my_library instead when the user wants to see their whole library."
      input_schema(
        properties: {
          added_game_ids: {
            type: 'array',
            items: { type: 'integer' },
            maxItems: MAX_GAMES,
            uniqueItems: true,
            description: 'IDs of the games you just added to the library.'
          },
          updated_game_ids: {
            type: 'array',
            items: { type: 'integer' },
            maxItems: MAX_GAMES,
            uniqueItems: true,
            description: 'IDs of the games already in the library that you just updated.'
          }
        },
        additionalProperties: false
      )
      annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)
      # legacy: also the flat `ui/resourceUri` key, for chat apps that predate `ui.resourceUri`.
      meta MCP::Apps.tool_meta(resource_uri: Resources::LibraryChangesView::RESOURCE_URI, legacy: true)

      def self.call(server_context:, added_game_ids: [], updated_game_ids: [])
        # A game added and then updated in the same batch counts as added.
        changes = added_game_ids.uniq.index_with('added')
        updated_game_ids.uniq.each { |id| changes[id] ||= 'updated' }
        return failure('Pass the IDs of the games you added or updated.') if changes.empty?
        return failure("Show at most #{MAX_GAMES} games at a time.") if changes.size > MAX_GAMES

        library = current_user(server_context).game_purchases.includes(*ENTRY_PRELOADS)
        entries = library.where(game_id: changes.keys).index_by(&:game_id)

        success(
          entries: changes.filter_map { |game_id, change| entries[game_id] && library_entry(entries[game_id]).merge(change: change) },
          not_in_library: changes.keys - entries.keys
        )
      end
    end
  end
end
