# frozen_string_literal: true

module Types
  class GameType < Types::BaseObject
    description "Video games"

    field :id, ID, null: false, description: "ID of the game."
    field :name, String, null: false, description: "Name of the game."
    field :release_date, GraphQL::Types::ISO8601Date, null: true, description: "The release date of the game."
    field :avg_rating, Float, null: true, description: "The average rating from all users who own the game."
    field :rating_count, Integer, null: false, method: :ratings_count, description: "The number of ratings across all game purchases associated to this game."
    field :wikidata_id, Integer, null: true, description: "Identifier for Wikidata."
    field :pcgamingwiki_id, String, null: true, description: "Identifier for PCGamingWiki."
    field :mobygames_id, Integer, null: true, description: "Identifier for the MobyGames database."
    field :giantbomb_id, String, null: true, description: "Page title of the game on the Giant Bomb Wiki, e.g. `Games/Portal_2`."
    field :epic_games_store_id, String, null: true, description: "Identifier for the Epic Games Store."
    field :gog_id, String, null: true, description: "Identifier for GOG.com."
    field :igdb_id, String, null: true, description: "Identifier for Internet Game Database."
    field :steam_app_ids, [Integer], null: false, description: "Identifier for Steam games. Games can have more than one Steam App ID, but most will only have one."
    field :created_at, GraphQL::Types::ISO8601DateTime, null: false, description: "When this game was first created."
    field :updated_at, GraphQL::Types::ISO8601DateTime, null: false, description: "When this game was last updated."

    # Assocations
    field :series, SeriesType, null: true, description: "The series that the game belongs to."
    field :developers, CompanyType.connection_type, null: false, short_list: true, description: "Developers of the game."
    field :publishers, CompanyType.connection_type, null: false, short_list: true, description: "Publishers of the game."
    field :engines, EngineType.connection_type, null: false, short_list: true, description: "Game engines that the game runs on."
    field :genres, GenreType.connection_type, null: false, short_list: true, description: "Genres of the game."
    field :platforms, PlatformType.connection_type, null: false, short_list: true, description: "Platforms the game is available on."
    field :owners, UserType.connection_type, null: false, description: "Users who have this game in their libraries."
    field :favoriters, UserType.connection_type, null: false, description: "Users who have favorited this game."
    field :owner_count, Integer, null: false, description: "The number of public, unbanned users who have this game in their library, the same as `owners.totalCount`. Unlike that, it is counted for a whole list of games in one query."
    field :reviews, GamePurchaseType.connection_type, null: false, description: "Library entries for this game that have comments, from public, unbanned users." do
      argument :sort_by, Enums::GameReviewSortType, required: false, default_value: 'recent', description: "The order to sort the reviews in."
    end
    field :activity, EventType.connection_type, null: false, description: "Activity Events about this game (library additions, completion status changes and favorites), from public, unbanned users."
    field :more_from_series, GameType.connection_type, null: false, description: "Other games in the same series as this game, most owned first (ties go to the oldest release). Empty if the game isn't in a series."

    field :cover_url, String, null: true, description: "URL for the game's cover image. `null` means the game has no associated cover." do
      argument :size, Enums::GameCoverSizeType, required: false, default_value: :small, description: "The size of the game cover image being requested."
    end
    field :cover_width, Integer, null: true, description: "Width in pixels of the game's original cover image, or `null` if the game has no cover or its size isn't known yet. Every `coverUrl` size keeps the original's shape, so this and `coverHeight` give the cover's aspect ratio before the image has loaded."
    field :cover_height, Integer, null: true, description: "Height in pixels of the game's original cover image, or `null` if the game has no cover or its size isn't known yet. See `coverWidth`."

    field :is_favorited, Boolean, null: true, resolver_method: :favorited?, description: "Whether the game is in the current user's favorites, or `null` if there is no logged-in user."
    field :is_in_library, Boolean, null: true, resolver_method: :in_library?, description: "Whether the game is in the current user's library, or `null` if there is no logged-in user."
    field :game_purchase_id, ID, null: true, description: 'The ID of the GamePurchase record if the game is in the current user\'s library, or `null` otherwise.'
    field :library_completion_status, Enums::GamePurchaseCompletionStatusType, null: true, description: "The current user's completion status for the game, or `null` if it isn't in their library, has no status, or there is no logged-in user."

    # These two connections are the inverse of `User#gamePurchases` and
    # `User#favoritedGames`, which UserType hides for private and banned users.
    # Without the same filter here they can be used to answer "does this
    # private/banned user own or like this game?". These are a public "who else
    # plays this" list, so they're restricted to public, unbanned accounts for
    # everyone, rather than being tailored to the viewer.
    def owners
      @object.purchasers.public_and_unbanned.with_attached_avatar
    end

    def favoriters
      @object.favoriters.public_and_unbanned.with_attached_avatar
    end

    def owner_count
      LazyOwnerCount.new(@context, @object.id)
    end

    REVIEW_ORDERS = {
      'recent' => [{ updated_at: :desc }, { id: :desc }],
      'highest_rating' => [Arel.sql('game_purchases.rating desc nulls last'), { id: :desc }],
      'lowest_rating' => [Arel.sql('game_purchases.rating asc nulls last'), { id: :desc }]
    }.freeze

    # Reviews are library entries with non-blank comments. Like `owners`, this
    # is a public list, so it only includes public, unbanned users for
    # everyone; GamePurchaseType.authorized? would otherwise drop private
    # users' entries one by one and break pagination.
    def reviews(sort_by:)
      @object.game_purchases
             .joins(:user)
             .merge(User.public_and_unbanned)
             .where.not(comments: '')
             .preload(:platforms, user: AttachmentPreloads::AVATAR)
             .order(*REVIEW_ORDERS.fetch(sort_by))
    end

    # Events whose eventable is one of this game's library entries or
    # favorites.
    #
    # This reads the two event tables directly, reaching each event through
    # the game's library entries and favorites (and the eventable_id indexes),
    # rather than filtering the new_events view. Postgres badly overestimates
    # how many events an `eventable_id IN (subquery)` filter on the view
    # matches, so it walked every event newest-first until it had a page's
    # worth: fine for a popular game, but every event in the table for one
    # with only a few. A game has at most a few hundred events, so finding
    # them all and sorting them is cheap. Each branch lists the new_events
    # view's columns, in its order.
    def activity
      purchase_events = Events::GamePurchaseEvent
                        .joins(:eventable)
                        .where(game_purchases: { game_id: @object.id })
                        .select(:id, :user_id, :eventable_id, :differences, :event_category, :created_at, :updated_at,
                                Arel.sql("'GamePurchase'::text AS eventable_type"))
      favorite_events = Events::FavoriteGameEvent
                        .joins(:eventable)
                        .where(favorite_games: { game_id: @object.id })
                        .select(:id, :user_id, :eventable_id, Arel.sql('NULL::jsonb AS differences'), :event_category, :created_at, :updated_at,
                                Arel.sql("'FavoriteGame'::text AS eventable_type"))

      Views::NewEvent.from(Arel.sql("(#{purchase_events.to_sql} UNION ALL #{favorite_events.to_sql}) AS new_events"))
                     .joins(:user)
                     .merge(User.public_and_unbanned)
                     .preload(user: AttachmentPreloads::AVATAR)
                     .recently_created
    end

    # The rest of the game's series, most owned first so the shelf shows the
    # games people know, falling back to release order (then id) for ties so
    # the list is stable rather than a random pick on every load. Reads the
    # game_purchases_count counter cache, and a series is small enough that
    # sorting its rows after the series_id index lookup costs nothing.
    def more_from_series
      return Game.none if @object.series_id.nil?

      Game.where(series_id: @object.series_id)
          .where.not(id: @object.id)
          .with_attached_cover
          .order(Arel.sql('games.game_purchases_count DESC, games.release_date ASC NULLS LAST, games.id ASC'))
    end

    # Get the Steam App ID values as an array.
    def steam_app_ids
      @object.steam_app_ids.map(&:app_id)
    end

    def cover_url(size:)
      cover = @object.sized_cover(size)
      return if cover.nil?

      cover.url
    end

    # The original's size comes from its blob's metadata, which Active Storage
    # fills in when it analyzes the upload in the background. Until then (or
    # if the image couldn't be read) the size is unknown.
    def cover_width
      cover_dimension('width')
    end

    def cover_height
      cover_dimension('height')
    end

    def favorited?
      return nil if @context[:current_user].nil?

      favorited_game_ids.include?(@object.id)
    end

    def in_library?
      return nil if @context[:current_user].nil?

      library_entries.key?(@object.id)
    end

    def game_purchase_id
      return nil if @context[:current_user].nil?

      library_entries[@object.id]&.first
    end

    def library_completion_status
      return nil if @context[:current_user].nil?

      library_entries[@object.id]&.last
    end

    private

    # The current user's library entries as `game_id => [id, completion_status]`,
    # cached for the duration of the request so isInLibrary/gamePurchaseId/
    # libraryCompletionStatus don't each fire a query per game, nor one each.
    def library_entries
      @context[:current_user_library_entries] ||=
        @context[:current_user].game_purchases.pluck(:game_id, :id, :completion_status)
                               .to_h { |game_id, id, status| [game_id, [id, status]] }
    end

    def favorited_game_ids
      @context[:current_user_favorited_game_ids] ||=
        @context[:current_user].favorite_games.pluck(:game_id).to_set
    end

    # @param key [String] 'width' or 'height'.
    # @return [Integer, nil]
    def cover_dimension(key)
      return unless @object.cover.attached?

      value = @object.cover.blob.metadata[key]
      value.is_a?(Integer) && value.positive? ? value : nil
    end
  end
end
