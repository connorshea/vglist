# frozen_string_literal: true

module VglistMcp
  module Tools
    class UpdateLibraryEntry < Base
      tool_name 'update_library_entry'
      title 'Update a game in my library'
      description "Change a game that's already in your vglist library. Only the fields you pass change; everything else stays as it is. Only pass what the user explicitly asked to change, and never make up a rating. Pass null to clear completion_status, rating, hours_played, start_date, or completion_date, but only when the user asked to clear that field. platform_ids and store_ids replace the whole list; an empty list clears them. This tool can't set the review."
      input_schema(
        properties: {
          game_id: { type: 'integer', description: 'The vglist game ID of the library entry to change.' },
          **UPDATE_ENTRY_PROPERTIES
        },
        required: ['game_id'],
        additionalProperties: false
      )
      annotations(read_only_hint: false, destructive_hint: true, idempotent_hint: true, open_world_hint: false)

      def self.call(server_context:, game_id:, **arguments)
        user = current_user(server_context)
        game_purchase = user.game_purchases.find_by(game_id: game_id)
        return failure("Game #{game_id} isn't in your library. Use add_game_to_library to add it.") if game_purchase.nil?
        return failure("You aren't allowed to change this library entry.") unless GamePurchasePolicy.new(user, game_purchase).update?

        attributes, error = entry_attributes(arguments, allow_clear: true)
        return failure(error) if error
        return failure('Pass at least one field to change.') if attributes.empty?

        return failure(game_purchase.errors.full_messages.to_sentence) unless game_purchase.update(attributes)

        success(updated: true, entry: library_entry(preload_entry(game_purchase)))
      end
    end
  end
end
