# frozen_string_literal: true

# Who can use the MCP server (/mcp) and connect clients to it: any confirmed
# account that isn't banned. Tools always act at member level, whatever the
# user's role.
class McpPolicy < ApplicationPolicy
  attr_reader :user

  def initialize(user, _record = nil)
    @user = user
  end

  def use?
    user.present? && !user.banned? && user.confirmed?
  end
end
