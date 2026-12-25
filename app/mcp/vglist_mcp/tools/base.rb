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

      # The fields update_library_entry can clear, by naming them in its
      # `clear` list. A null value is still rejected everywhere: some models
      # send null for optional arguments they mean to leave out, and that must
      # never wipe a field. Platforms and stores are cleared with an empty
      # list, and the replay count can be reset to 0.
      CLEARABLE_PROPERTIES = %w[completion_status rating hours_played start_date completion_date].freeze

      # The cover sizes a tool can ask for, from Game::COVER_SIZES. Tools
      # default to small, which is what the MCP Apps views show.
      COVER_SIZES = Game::COVER_SIZES.keys.map(&:to_s).freeze

      COVER_SIZE_PROPERTY = {
        type: 'string',
        enum: COVER_SIZES,
        description: "Which size of cover image to return: #{Game::COVER_SIZES.map { |size, (width, height)| "#{size} (at most #{width}x#{height})" }.join(', ')}. Defaults to small. Only ask for a larger size when you will show a cover larger than 200x300. A cover that was uploaded recently can come back at its original size, which may be larger."
      }.freeze

      # What library_entry reads, so a page of entries doesn't load each
      # game, cover, platform, and store with its own query.
      ENTRY_PRELOADS = [:platforms, :stores, { game: AttachmentPreloads::COVER }].freeze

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
        # cover_size is one of COVER_SIZES; see `cover`.
        # The review is read-only: no tool can set, edit, or clear it.
        def library_entry(game_purchase, include_review: false, cover_size: :small)
          entry = {
            game: {
              id: game_purchase.game.id,
              name: game_purchase.game.name,
              url: game_url(game_purchase.game),
              cover: cover(game_purchase.game, size: cover_size)
            },
            completion_status: game_purchase.completion_status,
            rating: game_purchase.rating,
            hours_played: game_purchase.hours_played&.to_f,
            replay_count: game_purchase.replay_count,
            start_date: game_purchase.start_date&.iso8601,
            completion_date: game_purchase.completion_date&.iso8601,
            platforms: game_purchase.platforms.map { |platform| { id: platform.id, name: platform.name } },
            stores: game_purchase.stores.map { |store| { id: store.id, name: store.name } },
            has_review: game_purchase.comments.present?,
            added_at: game_purchase.created_at.iso8601,
            updated_at: game_purchase.updated_at.iso8601
          }
          entry[:review] = game_purchase.comments.presence if include_review
          entry
        end

        # The game's cover at `size`, a key of Game::COVER_SIZES (small, at
        # most 200x300, by default), or nil when it has none. If that size
        # hasn't been made yet, ReadyVariant returns the original upload, so the
        # file can be larger than the size asked for. width and height are the
        # original image's, not the returned file's: every size keeps the
        # original's shape, so a view can reserve the right space before the
        # image loads. They're nil until Active Storage has analyzed the upload.
        def cover(game, size: :small)
          image = game.sized_cover(size.to_sym)
          return nil if image.nil?

          metadata = game.cover.blob.metadata
          {
            url: image.url,
            width: positive_integer(metadata['width']),
            height: positive_integer(metadata['height'])
          }
        end

        def positive_integer(value)
          value.is_a?(Integer) && value.positive? ? value : nil
        end

        # Turn tool arguments into GamePurchase attributes. Only keys the
        # model actually sent are included, so an update never touches a
        # field the user didn't mention. Returns [attributes, error].
        def entry_attributes(arguments)
          attributes = {}
          arguments.slice(*ENTRY_PROPERTIES.keys).each do |key, value|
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
          GamePurchase.includes(*ENTRY_PRELOADS).find(game_purchase.id)
        end
      end
    end
  end
end
