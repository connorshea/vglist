# frozen_string_literal: true

module VglistMcp
  module Resources
    # Base class for the MCP Apps views
    # (https://modelcontextprotocol.io/extensions/apps/overview): HTML pages
    # the chat app renders in a sandboxed iframe, linked from a tool's
    # `_meta.ui.resourceUri`.
    #
    # Each view is one hand-written HTML file next to its class, with no build
    # step. The parts every view needs (the host bridge in shared/host.js,
    # exposed to the page as `VglistView`, and the theme and cover styles in
    # shared/base.css) are inlined where the HTML has the
    # `/* VGLIST_SHARED_JS */` and `/* VGLIST_SHARED_CSS */` markers, so the
    # page the host gets is still a single self-contained document.
    #
    # The pages are static and the same for everyone: their data comes from
    # the tool result the chat app hands them, and anything more goes through
    # the chat app's tools/call, so they make no requests of their own and
    # need no auth or CORS here.
    #
    # Views are classes rather than `MCP::Apps.ui_resource`, which builds a
    # plain MCP::Resource: the gem only serves `resources/read` for class
    # resources, and the CSP has to go on the contents it returns.
    #
    # A view sets `uri`, `resource_name`, `title`, `description`, and
    # `html 'file_name.html'`.
    class View < MCP::Resource
      SHARED_DIRECTORY = File.join(__dir__, 'shared')
      SHARED_CSS_MARKER = '/* VGLIST_SHARED_CSS */'
      SHARED_JS_MARKER = '/* VGLIST_SHARED_JS */'

      class << self
        def inherited(subclass)
          super
          subclass.mime_type MCP::Apps::RESOURCE_MIME_TYPE
        end

        # The view's HTML file, in this directory.
        def html(file_name)
          @html_path = File.join(__dir__, file_name)
        end

        def contents
          MCP::Resource::TextContents.new(
            uri: uri,
            mime_type: MCP::Apps::RESOURCE_MIME_TYPE,
            text: document,
            meta: {
              ui: {
                # Covers are the only thing the pages load. Everything else
                # (scripts, styles) is inline, and they make no fetch calls.
                csp: { resourceDomains: [image_origin] },
                prefersBorder: true
              }
            }
          )
        end

        # The view's HTML with the shared CSS and JS inlined. The block forms
        # of `sub` keep backslashes in the shared files literal.
        def document
          File.read(@html_path)
              .sub(SHARED_CSS_MARKER) { File.read(File.join(SHARED_DIRECTORY, 'base.css')) }
              .sub(SHARED_JS_MARKER) { File.read(File.join(SHARED_DIRECTORY, 'host.js')) }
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
