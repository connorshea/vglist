# frozen_string_literal: true

# For details on the DSL available within this file, see https://guides.rubyonrails.org/routing.html
Rails.application.routes.draw do
  # Health check
  get '/health', to: 'api/health#show'

  # ActiveStorage's direct upload endpoint has no authentication and hands out
  # presigned upload URLs for the public bucket. Nothing in the app uses it, so
  # shadow it here (app routes are matched before the engine's) instead of
  # disabling `draw_routes` and redrawing the blob/representation routes and
  # URL helpers we do need.
  post '/rails/active_storage/direct_uploads', to: proc { [404, {}, []] }

  # JWT Authentication endpoints for the Vue SPA frontend
  namespace :api do
    post 'auth/sign_in', to: 'auth#sign_in'
    post 'auth/sign_up', to: 'auth#sign_up'
    delete 'auth/sign_out', to: 'auth#sign_out'
    get 'auth/me', to: 'auth#me'

    # Avatar upload for the signed-in user (multipart, cropped client-side).
    post 'users/me/avatar', to: 'avatars#create'

    # Admin-only download of every game's name, ID, Steam app IDs, and
    # Wikidata ID as JSON.
    namespace :admin do
      get 'games_export', to: 'games_exports#show'
    end
  end

  # Devise routes (for email confirmation, password reset via email links)
  devise_for :users, controllers: {
    confirmations: 'users/confirmations',
    passwords: 'users/passwords'
  }, skip: [:sessions, :registrations]

  # Execute GraphQL queries posted to '/graphql'. Signed-out queries can
  # also be sent as GET with a persisted document ID, so Cloudflare can cache
  # them (see GraphqlController#persisted_query).
  post "/graphql", to: "graphql#execute"
  get "/graphql", to: "graphql#execute"

  # MCP server for claude.ai (admin-only for now), and the OAuth endpoints
  # Claude uses to connect to it. See McpController and McpOauth. The
  # consent page is the SPA's /oauth/authorize route.
  get '/.well-known/oauth-protected-resource(/mcp)', to: 'mcp_oauth#protected_resource', format: false
  get '/.well-known/oauth-authorization-server', to: 'mcp_oauth#authorization_server', format: false
  post '/oauth/token', to: 'mcp_oauth#token', format: false
  match '/mcp', to: 'mcp#handle', via: [:get, :post, :delete], format: false

  # Link-preview HTML (Open Graph tags + Discord component embed) for game
  # pages. frontend/Caddyfile proxies link-preview crawlers here.
  get '/embeds/games/:id', to: 'embeds#game', constraints: { id: /\d+/ }, format: false

  # SPA fallback — serve the Vue frontend's index.html for all unmatched routes.
  # This must be the last route. In production, Rails serves the built frontend
  # from public/. In development, the Vite dev server handles frontend routes.
  get '*path', to: 'spa#index', constraints: ->(req) {
    !req.xhr? && req.format.html?
  }
  root to: 'spa#index'
end
