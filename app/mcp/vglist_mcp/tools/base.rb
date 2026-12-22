# frozen_string_literal: true

module VglistMcp
  module Tools
    # Shared helpers for the MCP tools. Each tool is a class with a `call`
    # class method, which the mcp gem runs with the tool's arguments and the
    # request's server context (built in VglistMcp::Server.build).
    class Base < MCP::Tool
      COMPLETION_STATUSES = GamePurchase.completion_statuses.keys.freeze

      # The largest value a 4-byte integer column can hold.
      MAX_INTEGER = 2_147_483_647

      # The library entry fields a tool may set. `comments` (the review) is
      # deliberately not here: tools can read the review, but never set,
      # edit, or clear it.
      ENTRY_PROPERTIES = {
        completion_status: {
          type: 'string',
          enum: COMPLETION_STATUSES,
          description: 'How far the user has gotten in the game. Only set this when the user said it.'
        },
        rating: {
          type: 'integer',
          minimum: 0,
          maximum: 100,
          description: "The user's score out of 100. Only set this when the user gave a score; never pick one yourself."
        },
        hours_played: {
          type: 'number',
          minimum: 0,
          maximum: GamePurchase::MAX_HOURS_PLAYED,
          description: 'Hours played. Only set this when the user said it.'
        },
        replay_count: {
          type: 'integer',
          minimum: 0,
          maximum: MAX_INTEGER,
          description: 'How many times the user has replayed the game. Only set this when the user said it.'
        },
        start_date: {
          type: 'string',
          format: 'date',
          description: 'When the user started the game, as YYYY-MM-DD. Only set this when the user gave the full date; never fill in a missing day or month.'
        },
        completion_date: {
          type: 'string',
          format: 'date',
          description: 'When the user finished the game, as YYYY-MM-DD. Only set this when the user gave the full date; never fill in a missing day or month.'
        },
        platform_ids: {
          type: 'array',
          items: { type: 'integer' },
          maxItems: 20,
          description: 'IDs of the platforms the user owns the game on, from list_platforms_and_stores. Only set this when the user said it.'
        },
        store_ids: {
          type: 'array',
          items: { type: 'integer' },
          maxItems: 20,
          description: 'IDs of the stores the user bought the game from, from list_platforms_and_stores. Only set this when the user said it.'
        }
      }.freeze

      # The fields update_library_entry can clear by passing null. Platforms
      # and stores are cleared with an empty list instead, and the replay
      # count can be reset to 0, so they stay non-nullable. Adding a game
      # uses ENTRY_PROPERTIES as is, so null is rejected there.
      CLEARABLE_PROPERTIES = %i[completion_status rating hours_played start_date completion_date].freeze

      CLEAR_HINT = ' Pass null to clear it, but only when the user asked to clear or remove it.'

      # ENTRY_PROPERTIES, with the clearable fields also accepting null.
      UPDATE_ENTRY_PROPERTIES = ENTRY_PROPERTIES.to_h do |key, schema|
        next [key, schema] unless CLEARABLE_PROPERTIES.include?(key)

        nullable = schema.merge(type: [schema[:type], 'null'], description: schema[:description] + CLEAR_HINT)
        # An enum restricts the value too, so null has to be one of its values.
        nullable[:enum] = [*schema[:enum], nil] if schema.key?(:enum)
        [key, nullable.freeze]
      end.freeze

      class << self
        def frontend_url
          ENV.fetch('FRONTEND_URL', 'http://localhost:5173')
        end

        private

        # The signed-in user. McpController rejects unauthenticated requests
        # before any tool runs, so this is never nil.
        def current_user(server_context)
          server_context[:user]
        end

        # A successful result, as structured content plus the same JSON as
        # text for clients that don't read structured content.
        def success(data)
          MCP::Tool::Response.new([{ type: 'text', text: data.to_json }], structured_content: data)
        end

        # An error the model should see and can react to, e.g. a game that
        # doesn't exist. Tool errors are results, not JSON-RPC errors.
        def failure(message)
          MCP::Tool::Response.new([{ type: 'text', text: message }], error: true)
        end

        def game_url(game)
          "#{frontend_url}/games/#{game.id}"
        end

        def game_summary(game, library_game_ids: nil)
          summary = {
            id: game.id,
            name: game.name,
            release_date: game.release_date&.iso8601,
            developers: game.developers.map(&:name),
            platforms: game.platforms.map(&:name),
            url: game_url(game)
          }
          summary[:in_my_library] = library_game_ids.include?(game.id) unless library_game_ids.nil?
          summary
        end

        # A library entry. `has_review` says whether the user wrote a review
        # (`comments`, which is blank rather than NULL when there is none);
        # with include_review: true the review text is included as `review`.
        # The review is read-only: no tool can set, edit, or clear it.
        def library_entry(game_purchase, include_review: false)
          entry = {
            game: { id: game_purchase.game.id, name: game_purchase.game.name, url: game_url(game_purchase.game) },
            completion_status: game_purchase.completion_status,
            rating: game_purchase.rating,
            hours_played: game_purchase.hours_played&.to_f,
            replay_count: game_purchase.replay_count,
            start_date: game_purchase.start_date&.iso8601,
            completion_date: game_purchase.completion_date&.iso8601,
            platforms: game_purchase.platforms.map { |platform| { id: platform.id, name: platform.name } },
            stores: game_purchase.stores.map { |store| { id: store.id, name: store.name } },
            has_review: game_purchase.comments.present?,
            added_at: game_purchase.created_at.iso8601
          }
          entry[:review] = game_purchase.comments.presence if include_review
          entry
        end

        # Turn tool arguments into GamePurchase attributes. Only keys the
        # model actually sent are included, so an update never touches a
        # field the user didn't mention. With allow_clear: true, a null for
        # one of CLEARABLE_PROPERTIES clears that field. Returns
        # [attributes, error].
        def entry_attributes(arguments, allow_clear: false)
          attributes = {}
          arguments.slice(*ENTRY_PROPERTIES.keys).each do |key, value|
            if value.nil?
              return [nil, "#{key} can't be null."] unless allow_clear && CLEARABLE_PROPERTIES.include?(key)

              attributes[key] = nil
              next
            end

            case key
            when :start_date, :completion_date
              date = parse_date(value)
              return [nil, "#{key} must be a full date in YYYY-MM-DD format."] if date.nil?

              attributes[key] = date
            when :platform_ids
              ids = value.uniq
              return [nil, 'One or more platform IDs do not exist.'] if Platform.where(id: ids).count != ids.size

              attributes[key] = ids
            when :store_ids
              ids = value.uniq
              return [nil, 'One or more store IDs do not exist.'] if Store.where(id: ids).count != ids.size

              attributes[key] = ids
            else
              attributes[key] = value
            end
          end
          [attributes, nil]
        end

        # Only full dates: Date.iso8601 also takes partial ones, and would
        # turn "2026-07" into July 1st, a day the user never gave.
        def parse_date(value)
          return nil unless value.match?(/\A\d{4}-\d{2}-\d{2}\z/)

          Date.iso8601(value)
        rescue Date::Error
          nil
        end

        def preload_entry(game_purchase)
          GamePurchase.includes(:game, :platforms, :stores).find(game_purchase.id)
        end
      end
    end
  end
end
