# frozen_string_literal: true

# Send errors raised inside the MCP server (e.g. a tool that crashes) to
# Sentry. The gem turns them into JSON-RPC errors, so they'd never reach
# Rails' error reporting otherwise. The context can hold the request and
# user, which Sentry already gets from McpController, so it isn't sent.
MCP.configure do |config|
  config.exception_reporter = lambda do |exception, _context|
    Rails.logger.error("[MCP] #{exception.class}: #{exception.message}")
    Sentry.capture_exception(exception, tags: { component: 'mcp' })
  end
end
