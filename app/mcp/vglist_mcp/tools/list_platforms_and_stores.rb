# frozen_string_literal: true

module VglistMcp
  module Tools
    class ListPlatformsAndStores < Base
      MAX_RESULTS = 50

      tool_name 'list_platforms_and_stores'
      title 'Find platforms and stores'
      description 'Look up platform IDs (e.g. Nintendo Switch, PlayStation 5) and store IDs (e.g. Steam, GOG) by name, for the platform_ids and store_ids of library entries.'
      input_schema(
        properties: {
          query: { type: 'string', maxLength: 100, description: 'Part of a platform or store name. Leave it out to list the most common platforms and all stores.' }
        },
        additionalProperties: false
      )
      annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      def self.call(server_context:, query: nil) # rubocop:disable Lint/UnusedMethodArgument
        platforms = Platform.order(games_count: :desc, id: :asc)
        stores = Store.order(:name, :id)
        if query.present?
          pattern = "%#{ActiveRecord::Base.sanitize_sql_like(query.strip)}%"
          platforms = platforms.where('platforms.name ILIKE ?', pattern)
          stores = stores.where('stores.name ILIKE ?', pattern)
        end

        success(
          platforms: platforms.limit(MAX_RESULTS).map { |platform| { id: platform.id, name: platform.name } },
          stores: stores.limit(MAX_RESULTS).map { |store| { id: store.id, name: store.name } }
        )
      end
    end
  end
end
