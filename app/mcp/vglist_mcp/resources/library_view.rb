# frozen_string_literal: true

module VglistMcp
  module Resources
    # The MCP Apps view (https://modelcontextprotocol.io/extensions/apps/overview)
    # that show_my_library links to: an HTML page the chat app renders in a
    # sandboxed iframe, showing the signed-in user's library with covers.
    #
    # The page is static and the same for everyone. It gets the user's
    # library from the tool result the chat app hands it, and pages or
    # filters by calling get_my_library through the chat app, so it makes no
    # requests of its own and needs no auth or CORS here.
    #
    # This is a class rather than `MCP::Apps.ui_resource`, which builds a
    # plain MCP::Resource: the gem only serves `resources/read` for class
    # resources, and the CSP has to go on the contents it returns.
    class LibraryView < MCP::Resource
      RESOURCE_URI = 'ui://vglist/library'
      HTML_PATH = File.join(__dir__, 'library_view.html')

      uri RESOURCE_URI
      resource_name 'library_view'
      title 'Your vglist library'
      description "Shows the user's vglist library, with covers, completion status, rating, and hours played."
      mime_type MCP::Apps::RESOURCE_MIME_TYPE

      class << self
        def contents
          MCP::Resource::TextContents.new(
            uri: RESOURCE_URI,
            mime_type: MCP::Apps::RESOURCE_MIME_TYPE,
            text: File.read(HTML_PATH),
            meta: {
              ui: {
                # Covers are the only thing the page loads. Everything else
                # (scripts, styles) is inline, and it makes no fetch calls.
                csp: { resourceDomains: [image_origin] },
                prefersBorder: true
              }
            }
          )
        end

        # Where cover images are served from: the R2 public host in
        # production, or this app itself for the local disk service, whose
        # URLs McpController builds from the request (ActiveStorage::SetCurrent).
        def image_origin
          service = ActiveStorage::Blob.service
          return service.public_host if service.respond_to?(:public_host)

          options = ActiveStorage::Current.url_options || {}
          uri_class = options[:protocol].to_s.start_with?('https') ? URI::HTTPS : URI::HTTP
          # Leaves out the port when it's the scheme's default.
          uri_class.build(host: options[:host], port: options[:port]).to_s
        end
      end
    end
  end
end
