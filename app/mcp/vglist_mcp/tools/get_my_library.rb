# frozen_string_literal: true

module VglistMcp
  module Tools
    class GetMyLibrary < Base
      MAX_LIMIT = 50
      SORTS = {
        'name' => :by_game_name,
        'rating' => :highest_rating,
        'hours_played' => :most_hours_played,
        'recently_added' => nil
      }.freeze

      tool_name 'get_my_library'
      title 'Get my library'
      description "Read games in your own vglist library as data, for when you need it for another step (such as finding an entry to update or computing a total) or the answer is a single fact. When the answer is a list of games, use show_my_library instead, with the same filters. Returns each game with its cover image (small by default; pass cover_size for a larger one; the cover's width and height are the original image's, not the returned file's), completion status, rating, hours played, dates, platforms, stores, and whether you wrote a review (has_review; get_game returns the review itself), when each was added (added_at), and when each last changed (updated_at). updated_at is when the entry was last edited, such as a status, rating, or hours change from the user or a Steam import, not when the game was last played; changing only platforms or stores does not move it. Filter by name, platform, or one or more completion statuses (for example, everything paused or in progress in one call). Paginated: pass next_offset back as offset to get the next page."

      # The filters, sort, and paging, which show_my_library takes too.
      LIBRARY_PROPERTIES = {
        search: { type: 'string', maxLength: 200, description: 'Only games whose name contains this.' },
        completion_statuses: {
          type: 'array',
          items: { type: 'string', enum: COMPLETION_STATUSES },
          minItems: 1,
          uniqueItems: true,
          description: 'Only games with any of these completion statuses, such as ["paused", "in_progress"].'
        },
        platform_id: { type: 'integer', description: 'Only games owned on this platform, from list_platforms_and_stores.' },
        sort: { type: 'string', enum: SORTS.keys, description: 'Sort order. Defaults to name.' },
        limit: { type: 'integer', minimum: 1, maximum: MAX_LIMIT, description: "Entries per page. Defaults to #{MAX_LIMIT}." },
        offset: { type: 'integer', minimum: 0, maximum: MAX_INTEGER, description: 'How many entries to skip, for pagination.' }
      }.freeze

      input_schema(
        properties: LIBRARY_PROPERTIES.merge(cover_size: COVER_SIZE_PROPERTY),
        additionalProperties: false
      )
      annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      def self.call(server_context:, search: nil, completion_statuses: nil, platform_id: nil, sort: 'name', limit: MAX_LIMIT, offset: 0, cover_size: 'small')
        entries = current_user(server_context).game_purchases
        entries = entries.with_game_name_matching(search.strip) if search.present?
        entries = entries.where(completion_status: completion_statuses) if completion_statuses
        entries = entries.on_any_platform([platform_id]) if platform_id
        total_count = entries.count

        scope = SORTS.fetch(sort)
        entries = scope ? entries.public_send(scope) : entries.order(created_at: :desc, id: :desc)
        page = entries.includes(*ENTRY_PRELOADS).offset(offset).limit(limit).to_a
        next_offset = offset + page.size

        success(
          total_count: total_count,
          entries: page.map { |entry| library_entry(entry, cover_size: cover_size) },
          next_offset: next_offset < total_count ? next_offset : nil
        )
      end
    end
  end
end
