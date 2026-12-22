# frozen_string_literal: true

module VglistMcp
  module Tools
    class SearchSeries < Base
      MAX_LIMIT = 25

      tool_name 'search_series'
      title 'Search series'
      description "Search vglist's game series (e.g. Mass Effect, The Legend of Zelda) by name. Returns up to 25 matches with their IDs and how many games each has. Use list_series_games to see a series' games."
      input_schema(
        properties: {
          query: { type: 'string', minLength: 1, maxLength: 200, description: 'The series name, or part of it.' },
          limit: { type: 'integer', minimum: 1, maximum: MAX_LIMIT, description: "How many results to return. Defaults to #{MAX_LIMIT}." }
        },
        required: ['query'],
        additionalProperties: false
      )
      annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      def self.call(server_context:, query:, limit: MAX_LIMIT) # rubocop:disable Lint/UnusedMethodArgument
        series = Series.search(query.strip).limit(limit).to_a

        success(series: series.map { |s| { id: s.id, name: s.name, games_count: s.games_count } })
      end
    end
  end
end
