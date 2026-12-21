# frozen_string_literal: true

class Mutations::Mcp::DisconnectMcpConnection < Mutations::BaseMutation
  description "Disconnect an MCP client (e.g. claude.ai) from the current user's account. Its tokens stop working right away."

  argument :id, ID, required: true, description: "The ID of the connection to remove."

  field :disconnected, Boolean, null: false, description: "Whether the connection was removed."

  def resolve(id:)
    user = context[:current_user]
    raise GraphQL::ExecutionError, "You must be logged in to disconnect an app." if user.nil?

    # Scoped to the current user, so another user's connection is "not found".
    grant = user.mcp_grants.find_by(id: id)
    raise GraphQL::ExecutionError, "Connection not found." if grant.nil?

    { disconnected: grant.destroy.destroyed? }
  end
end
