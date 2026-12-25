# frozen_string_literal: true

module VglistMcp
  module Tools
    # get_my_library, linked to an MCP Apps view (Resources::LibraryView) so
    # chat apps that support it show the library with covers. It returns the
    # same text and structured content, for chat apps that don't.
    #
    # The view isn't linked to the editing tools: a batch of edits would
    # render one library per call.
    class ShowMyLibrary < GetMyLibrary
      tool_name 'show_my_library'
      title 'Show my library'
      description "Show the user's own vglist library as an interactive view with covers, completion status, rating, and hours played, in chat apps that support it; the user can page through and filter it there. Takes the same filters as get_my_library and returns the same data. Use it whenever the answer to the user's question is a list of games from their library, passing the matching filters: \"what am I playing?\" (in_progress), \"what's in my backlog?\" (unplayed), or \"what do I have on Switch?\" (platform_id). Also use it when the user asks to see their library, or once at the end after you've finished all edits, never after each edit. Use get_my_library instead when you only need the data yourself or the answer is a single fact."
      # The same filters as get_my_library, but no cover_size: the view shows
      # small covers, and it pages through get_my_library with these arguments.
      input_schema(properties: LIBRARY_PROPERTIES, additionalProperties: false)
      annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)
      # legacy: also the flat `ui/resourceUri` key, for chat apps that predate `ui.resourceUri`.
      meta MCP::Apps.tool_meta(resource_uri: Resources::LibraryView::RESOURCE_URI, legacy: true)
    end
  end
end
