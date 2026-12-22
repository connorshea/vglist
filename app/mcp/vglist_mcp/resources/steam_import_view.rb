# frozen_string_literal: true

module VglistMcp
  module Resources
    # The view import_steam_library links to: what the import changed, with
    # covers for the added games, old and new hours for the updated ones, and
    # the Steam games that didn't match anything on vglist. View-only: it
    # calls no tools, so it can never start another import.
    class SteamImportView < View
      RESOURCE_URI = 'ui://vglist/steam-import'

      uri RESOURCE_URI
      resource_name 'steam_import_view'
      title 'Steam import results'
      description 'Shows what a Steam import changed in the user\'s vglist library: games added, hours played updated, and Steam games not found on vglist.'
      html 'steam_import_view.html'
    end
  end
end
