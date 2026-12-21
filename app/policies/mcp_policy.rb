# frozen_string_literal: true

# Who can use the MCP server (/mcp) and connect clients to it. Admins only
# for now; widen `use?` to open it up.
class McpPolicy < ApplicationPolicy
  attr_reader :user

  def initialize(user, _record = nil)
    @user = user
  end

  def use?
    user.present? && user.admin? && !user.banned? && user.confirmed?
  end
end
