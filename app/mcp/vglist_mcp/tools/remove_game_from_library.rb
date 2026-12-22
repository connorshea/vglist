# frozen_string_literal: true

module VglistMcp
  module Tools
    class RemoveGameFromLibrary < Base
      tool_name 'remove_game_from_library'
      title 'Remove a game from my library'
      description "Remove a game from your vglist library, deleting its library entry (status, rating, hours played, dates, platforms, stores, and review). This can't be undone, so only do it when the user asked to remove that game."
      input_schema(
        properties: {
          game_id: { type: 'integer', description: 'The vglist game ID of the library entry to remove.' }
        },
        required: ['game_id'],
        additionalProperties: false
      )
      annotations(read_only_hint: false, destructive_hint: true, idempotent_hint: true, open_world_hint: false)

      def self.call(server_context:, game_id:)
        user = current_user(server_context)
        game_purchase = user.game_purchases.includes(:game).find_by(game_id: game_id)
        return failure("Game #{game_id} isn't in your library.") if game_purchase.nil?
        return failure("You aren't allowed to remove this library entry.") unless GamePurchasePolicy.new(user, game_purchase).destroy?

        return failure(game_purchase.errors.full_messages.to_sentence) unless game_purchase.destroy

        success(removed: true, game: { id: game_purchase.game.id, name: game_purchase.game.name })
      end
    end
  end
end
