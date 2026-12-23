# frozen_string_literal: true

module VglistMcp
  # Builds the MCP server for one request. McpController authenticates the
  # request first, so every tool runs as `user`, who is always signed in.
  module Server
    NAME = 'vglist'

    INSTRUCTIONS = <<~TEXT.squish
      vglist is a site for tracking your video game library. These tools search
      vglist's game catalog and read or change the signed-in user's own library.
      They can't see other users.
      Only pass values the user explicitly gave you. Never guess or fill in a
      rating, completion status, hours played, dates, platforms, or stores on
      your own: leave out anything the user didn't state. Ratings are out of 100,
      so convert other scales (e.g. 4/5 is 80) only when the user gives a score.
      Before adding a game, use search_games to find its ID, and confirm with the
      user when more than one game could match. Use list_platforms_and_stores to
      turn platform and store names into IDs. To work with a whole series, find
      it with search_series, then list its games with list_series_games.
      To clear a field on a library entry, list it in update_library_entry's
      `clear` (never send null), and only when the user asked to clear or
      remove that value.
      When the user asks which of their games match something, such as what
      they're playing or what's in their backlog, answer with show_my_library
      and the matching filters rather than a text list. To show the user their
      library with covers after edits, call show_my_library once, after all
      edits are done, not after each one. After adding or updating
      games, call show_library_changes once with every game you added or
      updated, so the user sees them; never call it after each edit.
      You can read the user's own reviews (get_game), but no tool can write,
      edit, or clear one. Removing a game also deletes its review, so mention
      the review before removing a game that has one.
    TEXT

    TOOLS = [
      Tools::SearchGames,
      Tools::GetGame,
      Tools::ListPlatformsAndStores,
      Tools::SearchSeries,
      Tools::ListSeriesGames,
      Tools::GetMyLibrary,
      Tools::ShowMyLibrary,
      Tools::ShowLibraryChanges,
      Tools::AddGameToLibrary,
      Tools::UpdateLibraryEntry,
      Tools::RemoveGameFromLibrary,
      Tools::ImportSteamLibrary
    ].freeze

    # MCP Apps views (ui:// resources) that tools link to.
    RESOURCES = [Resources::LibraryView, Resources::LibraryChangesView, Resources::SteamImportView].freeze

    def self.build(user:)
      MCP::Server.new(
        name: NAME,
        title: 'vglist',
        version: '1.0.0',
        website_url: Tools::Base.frontend_url,
        instructions: INSTRUCTIONS,
        # The gem advertises prompts and logging too by default. `resources`
        # and the MCP Apps extension are only for the interactive views.
        capabilities: { tools: {}, resources: {}, extensions: MCP::Apps.capability },
        tools: TOOLS,
        resources: RESOURCES,
        server_context: { user: user }
      )
    end
  end
end
