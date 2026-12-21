# frozen_string_literal: true

module Types
  class McpConnectedAppType < Types::BaseObject
    description "An MCP client (e.g. claude.ai) connected to the current user's account. Only visible to its owner."

    field :id, ID, null: false, description: "ID of the connection."
    field :client_name, String, null: false, description: "A readable name for the client, e.g. \"Claude\"."
    field :last_used_at, GraphQL::Types::ISO8601DateTime, null: true, description: "When the client last called the MCP server. `null` if it hasn't yet."
    field :created_at, GraphQL::Types::ISO8601DateTime, null: false, description: "When the client was connected."
  end
end
