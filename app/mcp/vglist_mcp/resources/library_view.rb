# frozen_string_literal: true

module VglistMcp
  module Resources
    # The view show_my_library links to: the signed-in user's library with
    # covers. It pages and filters by calling get_my_library through the chat
    # app.
    class LibraryView < View
      RESOURCE_URI = 'ui://vglist/library'

      uri RESOURCE_URI
      resource_name 'library_view'
      title 'Your vglist library'
      description "Shows the user's vglist library, with covers, completion status, rating, and hours played."
      html 'library_view.html'
    end
  end
end
