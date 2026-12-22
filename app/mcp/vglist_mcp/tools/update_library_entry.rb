# frozen_string_literal: true

module VglistMcp
  module Tools
    class UpdateLibraryEntry < Base
      tool_name 'update_library_entry'
      title 'Update a game in my library'
      description "Change a game that's already in your vglist library. Only the fields you pass change; everything else stays as it is. Only pass what the user explicitly asked to change, and never make up a rating. To remove a value, list the field in `clear`, but only when the user asked to clear or remove that value; never send null. platform_ids and store_ids replace the whole list; an empty list clears them. This tool can't set the review. Once you've finished adding and updating games, call show_library_changes once to show the user what changed."
      input_schema(
        properties: {
          game_id: { type: 'integer', description: 'The vglist game ID of the library entry to change.' },
          **ENTRY_PROPERTIES,
          clear: {
            type: 'array',
            items: { type: 'string', enum: CLEARABLE_PROPERTIES },
            uniqueItems: true,
            description: 'Fields to clear, so they have no value. Only list a field when the user asked to clear or remove it, and never one you also set in this call.'
          }
        },
        required: ['game_id'],
        additionalProperties: false
      )
      annotations(read_only_hint: false, destructive_hint: true, idempotent_hint: true, open_world_hint: false)

      def self.call(server_context:, game_id:, clear: [], **arguments)
        user = current_user(server_context)
        game_purchase = user.game_purchases.find_by(game_id: game_id)
        return failure("Game #{game_id} isn't in your library. Use add_game_to_library to add it.") if game_purchase.nil?
        return failure("You aren't allowed to change this library entry.") unless GamePurchasePolicy.new(user, game_purchase).update?

        attributes, error = entry_attributes(arguments)
        return failure(error) if error

        # A second check behind the schema's enum, so nothing outside
        # CLEARABLE_PROPERTIES (the review above all) can ever be cleared.
        clear = clear.map(&:to_s)
        return failure("These fields can't be cleared: #{(clear - CLEARABLE_PROPERTIES).join(', ')}.") unless (clear - CLEARABLE_PROPERTIES).empty?

        both = clear & attributes.keys.map(&:to_s)
        return failure("Either set or clear a field, not both: #{both.join(', ')}.") if both.any?

        clear.each { |field| attributes[field.to_sym] = nil }
        return failure('Pass at least one field to change.') if attributes.empty?

        return failure(game_purchase.errors.full_messages.to_sentence) unless game_purchase.update(attributes)

        success(updated: true, entry: library_entry(preload_entry(game_purchase)))
      end
    end
  end
end
