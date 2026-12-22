# frozen_string_literal: true

module VglistMcp
  module Resources
    # The view show_library_changes links to: the games the assistant just
    # added to or updated in the library, each with its cover and every
    # detail of the library entry.
    class LibraryChangesView < View
      RESOURCE_URI = 'ui://vglist/library-changes'

      uri RESOURCE_URI
      resource_name 'library_changes_view'
      title 'Games added or updated in your vglist library'
      description 'Shows the games just added to or updated in the user\'s vglist library, with covers, completion status, rating, hours played, replays, dates, platforms, and stores.'
      html 'library_changes_view.html'
    end
  end
end
