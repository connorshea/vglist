# frozen_string_literal: true

module VglistMcp
  module Tools
    class AddGameToLibrary < Base
      tool_name 'add_game_to_library'
      title 'Add a game to my library'
      description "Add a game to your vglist library. Only include the details the user explicitly gave; leave everything else out. Never make up a rating. This tool can't set the review. Once you've finished adding and updating games, call show_library_changes once to show the user what changed."
      input_schema(
        properties: {
          game_id: { type: 'integer', description: 'The vglist game ID, from search_games.' },
          **ENTRY_PROPERTIES
        },
        required: ['game_id'],
        additionalProperties: false
      )
      annotations(read_only_hint: false, destructive_hint: false, idempotent_hint: false, open_world_hint: false)

      def self.call(server_context:, game_id:, **arguments)
        user = current_user(server_context)
        game = Game.find_by(id: game_id)
        return failure("No game with ID #{game_id} exists.") if game.nil?
        return failure("#{game.name} is already in your library. Use update_library_entry to change it.") if user.game_purchases.exists?(game: game)
        return failure("You aren't allowed to add games to your library.") unless GamePurchasePolicy.new(user, nil).create?

        attributes, error = entry_attributes(arguments)
        return failure(error) if error

        game_purchase = GamePurchase.new(user: user, game: game, **attributes)
        return failure(game_purchase.errors.full_messages.to_sentence) unless game_purchase.save

        success(added: true, entry: library_entry(preload_entry(game_purchase)))
      end
    end
  end
end
