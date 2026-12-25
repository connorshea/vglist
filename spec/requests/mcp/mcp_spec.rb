# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'MCP server', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:member) { create(:confirmed_user) }
  let(:access_token) { create(:mcp_grant, user: member).issue_tokens![:access_token] }

  def mcp(method, params = nil, token: access_token)
    headers = {
      'Content-Type' => 'application/json',
      'Accept' => 'application/json, text/event-stream',
      'MCP-Protocol-Version' => '2025-11-25'
    }
    headers['Authorization'] = "Bearer #{token}" if token
    post '/mcp', params: { jsonrpc: '2.0', id: 1, method: method, params: params }.compact.to_json, headers: headers
    response.parsed_body
  end

  def call_tool(name, arguments = {})
    mcp('tools/call', { name: name, arguments: arguments })['result']
  end

  describe 'authentication' do
    it 'rejects requests without a token before any MCP handling' do
      mcp('initialize', { protocolVersion: '2025-11-25', capabilities: {}, clientInfo: { name: 'test', version: '1' } }, token: nil)

      expect(response).to have_http_status(:unauthorized)
      expect(response.headers['WWW-Authenticate']).to eq(
        'Bearer resource_metadata="http://localhost:3000/.well-known/oauth-protected-resource/mcp", scope="library"'
      )
    end

    it 'rejects invalid and expired tokens' do
      mcp('tools/list', token: 'vgla_nope')
      expect(response).to have_http_status(:unauthorized)
      expect(response.headers['WWW-Authenticate']).to include('error="invalid_token"')

      token = access_token
      McpGrant.last.update!(access_token_expires_at: 1.second.ago)
      mcp('tools/list', token: token)
      expect(response).to have_http_status(:unauthorized)
    end

    it "doesn't accept the SPA's JWTs" do
      mcp('tools/list', token: JwtService.encode(member))
      expect(response).to have_http_status(:unauthorized)
    end

    it 'rejects users whose email is no longer confirmed' do
      token = access_token
      member.update!(confirmed_at: nil)
      mcp('tools/list', token: token)
      expect(response).to have_http_status(:forbidden)
    end

    it 'rejects banned users' do
      token = access_token
      member.update!(banned: true)
      mcp('tools/list', token: token)
      expect(response).to have_http_status(:forbidden)
    end

    it "doesn't accept MCP tokens on GraphQL" do
      post graphql_path,
        params: { query: '{ currentUser { id } }' }.to_json,
        headers: { 'Content-Type' => 'application/json', 'Authorization' => "Bearer #{access_token}" }
      expect(response.parsed_body.dig('data', 'currentUser')).to be_nil
    end
  end

  it 'initializes and lists exactly the library tools', :aggregate_failures do
    result = mcp('initialize', { protocolVersion: '2025-11-25', capabilities: {}, clientInfo: { name: 'test', version: '1' } })['result']
    expect(result['serverInfo']['name']).to eq('vglist')
    expect(result['capabilities']).to eq(
      'tools' => {},
      'resources' => {},
      'extensions' => { 'io.modelcontextprotocol/ui' => { 'mimeTypes' => ['text/html;profile=mcp-app'] } }
    )
    expect(result['instructions']).to include('Only pass values the user explicitly gave you')

    tools = mcp('tools/list')['result']['tools']
    expect(tools.pluck('name')).to contain_exactly(
      'search_games', 'get_game', 'list_platforms_and_stores', 'search_series', 'list_series_games', 'get_my_library', 'show_my_library',
      'show_library_changes',
      'add_game_to_library', 'update_library_entry', 'remove_game_from_library', 'import_steam_library'
    )
  end

  it 'marks the tools that overwrite or delete data as destructive, so assistants can ask first' do
    tools = mcp('tools/list')['result']['tools']
    expect(tools.select { |tool| tool.dig('annotations', 'destructiveHint') }.pluck('name')).to contain_exactly(
      'update_library_entry', 'remove_game_from_library', 'import_steam_library'
    )
  end

  it 'never exposes the review field in any tool schema' do
    tools = mcp('tools/list')['result']['tools']
    expect(tools.to_json).not_to include('comments')
  end

  describe 'search_games' do
    it 'finds games and says which are in my library' do
      owned = create(:game, name: 'Hollow Knight')
      create(:game, name: 'Hollow Knight: Silksong')
      create(:game_purchase, user: member, game: owned)

      games = call_tool('search_games', { query: 'hollow knight' })['structuredContent']['games']
      expect(games.pluck('name')).to include('Hollow Knight', 'Hollow Knight: Silksong')
      expect(games.find { |game| game['id'] == owned.id }['in_my_library']).to be(true)
    end

    it 'filters by platform and release year', :aggregate_failures do
      switch = create(:platform, name: 'Nintendo Switch')
      on_switch = create(:game, name: 'Hollow Knight', release_date: Date.new(2018, 6, 12), platforms: [switch])
      create(:game, name: 'Hollow Knight: Silksong', release_date: Date.new(2025, 9, 4))

      by_platform = call_tool('search_games', { query: 'hollow knight', platform_id: switch.id })['structuredContent']['games']
      expect(by_platform.pluck('id')).to eq([on_switch.id])

      by_year = call_tool('search_games', { query: 'hollow knight', release_year: 2025 })['structuredContent']['games']
      expect(by_year.pluck('name')).to eq(['Hollow Knight: Silksong'])

      expect(call_tool('search_games', { query: 'hollow knight', platform_id: switch.id, release_year: 2025 })['structuredContent']['games']).to eq([])
      expect(call_tool('search_games', { query: 'hollow knight', platform_id: 0 })['isError']).to be(true)
    end

    it 'finds a game by its Steam app ID' do
      game = create(:game, name: 'Hollow Knight')
      create(:steam_app_id, game: game, app_id: 367_520)
      create(:game, name: 'Hollow Knight: Silksong')
      create(:game_purchase, user: member, game: game)

      games = call_tool('search_games', { steam_app_id: 367_520 })['structuredContent']['games']
      expect(games.pluck('id')).to eq([game.id])
      expect(games.first['in_my_library']).to be(true)

      expect(call_tool('search_games', { steam_app_id: 1 })['structuredContent']['games']).to eq([])
    end

    it 'finds a game by its Wikidata ID, with or without the Q', :aggregate_failures do
      game = create(:game, name: 'Hollow Knight', wikidata_id: 19_597_079)
      create(:game, name: 'Hollow Knight: Silksong')

      expect(call_tool('search_games', { wikidata_id: 'Q19597079' })['structuredContent']['games'].pluck('id')).to eq([game.id])
      expect(call_tool('search_games', { wikidata_id: '19597079' })['structuredContent']['games'].pluck('id')).to eq([game.id])
      expect(call_tool('search_games', { wikidata_id: 'Q1' })['structuredContent']['games']).to eq([])
      expect(call_tool('search_games', { wikidata_id: 'Hollow Knight' })['isError']).to be(true)
    end

    it 'requires exactly one of a name, Steam app ID, or Wikidata ID' do
      create(:game, name: 'Hollow Knight', wikidata_id: 19_597_079)

      expect(call_tool('search_games', {})['isError']).to be(true)
      expect(call_tool('search_games', { query: 'hollow knight', wikidata_id: 'Q19597079' })['isError']).to be(true)
    end
  end

  describe 'get_game' do
    it 'returns details and my entry, with my review', :aggregate_failures do
      game = create(:game, name: 'Celeste')
      create(:game_purchase, user: member, game: game, rating: 95, comments: 'my review')

      result = call_tool('get_game', { game_id: game.id })
      expect(result['structuredContent']).to include('name' => 'Celeste', 'url' => "http://localhost:5173/games/#{game.id}")
      expect(result['structuredContent']['my_library_entry']).to include('rating' => 95, 'review' => 'my review', 'has_review' => true)
    end

    it 'returns a null review when mine is blank' do
      game = create(:game)
      create(:game_purchase, user: member, game: game, comments: '')

      entry = call_tool('get_game', { game_id: game.id })['structuredContent']['my_library_entry']
      expect(entry).to include('review' => nil, 'has_review' => false)
    end

    it "never returns another user's review of the same game", :aggregate_failures do
      game = create(:game)
      create(:game_purchase, user: create(:user), game: game, comments: 'their review')
      create(:game_purchase, user: member, game: game)

      result = call_tool('get_game', { game_id: game.id })
      expect(result['structuredContent']['my_library_entry']).to include('review' => nil, 'has_review' => false)
      expect(result.to_json).not_to include('their review')
    end

    it 'returns when my entry was added and last updated' do
      game = create(:game)
      entry = create(:game_purchase, user: member, game: game)

      result = call_tool('get_game', { game_id: game.id })['structuredContent']['my_library_entry']
      expect(result).to include(
        'added_at' => entry.created_at.iso8601, 'updated_at' => entry.updated_at.iso8601
      )
    end

    it 'reports a missing game as a tool error' do
      expect(call_tool('get_game', { game_id: 0 })).to include('isError' => true)
    end

    describe 'cover_size' do
      let(:game) { create(:game_with_cover) }

      # The URL a request returns for this size of the cover.
      def variant_url(size)
        ActiveStorage::Current.set(url_options: { protocol: 'http', host: 'www.example.com', port: nil }) { game.cover.variant(size).url }
      end

      before(:each) do
        Game::COVER_SIZES.each_key { |size| game.cover.variant(size).processed }
        create(:game_purchase, user: member, game: game)
      end

      def cover_url(arguments = {})
        call_tool('get_game', { game_id: game.id }.merge(arguments))['structuredContent']['my_library_entry']['game']['cover']['url']
      end

      it 'returns the small cover by default' do
        expect(cover_url).to eq(variant_url(:small))
      end

      it 'returns the cover in the size asked for', :aggregate_failures do
        Game::COVER_SIZES.each_key do |size|
          expect(cover_url(cover_size: size.to_s)).to eq(variant_url(size))
        end
      end

      it 'rejects an unknown size' do
        expect(call_tool('get_game', { game_id: game.id, cover_size: 'huge' })['isError']).to be(true)
      end

      it 'returns a null cover for a game without one' do
        coverless = create(:game_purchase, user: member)
        entry = call_tool('get_game', { game_id: coverless.game_id, cover_size: 'large' })['structuredContent']['my_library_entry']
        expect(entry['game']['cover']).to be_nil
      end
    end
  end

  describe 'list_platforms_and_stores' do
    it 'finds platforms and stores by name' do
      create(:platform, name: 'Nintendo Switch')
      create(:store, name: 'Steam')

      result = call_tool('list_platforms_and_stores', { query: 'switch' })['structuredContent']
      expect(result['platforms'].pluck('name')).to eq(['Nintendo Switch'])
      expect(result['stores']).to eq([])
    end
  end

  describe 'search_series' do
    it 'finds series by name with their game counts', :aggregate_failures do
      mass_effect = create(:series, name: 'Mass Effect')
      create(:series, name: 'Half-Life')
      create_list(:game, 2, series: mass_effect)

      series = call_tool('search_series', { query: 'mass' })['structuredContent']['series']
      expect(series).to eq([{ 'id' => mass_effect.id, 'name' => 'Mass Effect', 'games_count' => 2 }])
      expect(call_tool('search_series', { query: 'nothing like it' })['structuredContent']['series']).to eq([])
    end

    it 'caps the results at the limit' do
      create(:series, name: 'Final Fantasy')
      create(:series, name: 'Final Fantasy Tactics')

      expect(call_tool('search_series', { query: 'final fantasy', limit: 1 })['structuredContent']['series'].size).to eq(1)
    end
  end

  describe 'list_series_games' do
    let(:series) { create(:series, name: 'Mass Effect') }
    let!(:sequel) { create(:game, name: 'Mass Effect 2', series: series, release_date: Date.new(2010, 1, 26)) }
    let!(:original) { create(:game, name: 'Mass Effect', series: series, release_date: Date.new(2007, 11, 20)) }
    let!(:undated) { create(:game, name: 'Mass Effect 5', series: series, release_date: nil) }

    before(:each) { create(:game, name: 'Not in the series') }

    it 'lists the games in release order, undated last, and says which are in my library', :aggregate_failures do
      create(:game_purchase, user: member, game: sequel)

      result = call_tool('list_series_games', { series_id: series.id })['structuredContent']
      expect(result['series']).to eq('id' => series.id, 'name' => 'Mass Effect')
      expect(result['total_count']).to eq(3)
      expect(result['games'].pluck('id')).to eq([original.id, sequel.id, undated.id])
      expect(result['games'].pluck('release_date')).to eq(['2007-11-20', '2010-01-26', nil])
      expect(result['games'].pluck('in_my_library')).to eq([false, true, false])
      expect(result['next_offset']).to be_nil
    end

    it 'paginates', :aggregate_failures do
      first_page = call_tool('list_series_games', { series_id: series.id, limit: 2 })['structuredContent']
      expect(first_page['games'].pluck('id')).to eq([original.id, sequel.id])
      expect(first_page['next_offset']).to eq(2)

      second_page = call_tool('list_series_games', { series_id: series.id, limit: 2, offset: 2 })['structuredContent']
      expect(second_page['games'].pluck('id')).to eq([undated.id])
      expect(second_page['next_offset']).to be_nil
    end

    it "errors for a series that doesn't exist" do
      expect(call_tool('list_series_games', { series_id: 0 })).to include('isError' => true)
    end
  end

  describe 'get_my_library' do
    it "lists only the current user's library, saying whether each has a review but not its text", :aggregate_failures do
      reviewed = create(:game_purchase, user: member, comments: 'my review', completion_status: :completed)
      unreviewed = create(:game_purchase, user: member)
      create(:game_purchase, user: create(:user), game: unreviewed.game, comments: 'their review')

      result = call_tool('get_my_library')
      entries = result['structuredContent']['entries'].index_by { |entry| entry['game']['id'] }
      expect(result['structuredContent']['total_count']).to eq(2)
      expect(entries[reviewed.game_id]).to include('has_review' => true)
      expect(entries[unreviewed.game_id]).to include('has_review' => false)
      expect(entries.values).to all(satisfy { |entry| !entry.key?('review') })
      expect(result.to_json).not_to include('my review')
      expect(result.to_json).not_to include('their review')
    end

    it 'returns when each entry was added and last updated' do
      entry = travel_to(2.days.ago) { create(:game_purchase, user: member) }
      entry.update!(rating: 80)

      result = call_tool('get_my_library')['structuredContent']['entries'].first
      expect(result).to include('added_at' => entry.created_at.iso8601, 'updated_at' => entry.reload.updated_at.iso8601)
    end

    it "returns each game's cover, or null when it has none", :aggregate_failures do
      with_cover = create(:game_purchase, user: member, game: create(:game_with_cover, name: 'A'))
      with_cover.game.cover.blob.update!(metadata: { 'width' => 600, 'height' => 900, 'analyzed' => true })
      create(:game_purchase, user: member, game: create(:game, name: 'B'))

      entries = call_tool('get_my_library')['structuredContent']['entries']
      expect(entries.first['game']['cover']).to include('width' => 600, 'height' => 900)
      expect(entries.first['game']['cover']['url']).to start_with('http://www.example.com/rails/active_storage/')
      expect(entries.second['game']['cover']).to be_nil
    end

    it 'filters and paginates' do
      create_list(:game_purchase, 3, user: member, completion_status: :completed)
      create(:game_purchase, user: member, completion_status: :dropped)

      page = call_tool('get_my_library', { completion_statuses: ['completed'], limit: 2 })['structuredContent']
      expect(page).to include('total_count' => 3, 'next_offset' => 2)

      page = call_tool('get_my_library', { completion_statuses: ['completed'], limit: 2, offset: 2 })['structuredContent']
      expect(page['entries'].size).to eq(1)
      expect(page['next_offset']).to be_nil
    end

    it 'filters by more than one completion status and paginates across them', :aggregate_failures do
      paused = create_list(:game_purchase, 2, user: member, completion_status: :paused)
      in_progress = create(:game_purchase, user: member, completion_status: :in_progress)
      create(:game_purchase, user: member, completion_status: :completed)
      create(:game_purchase, user: member)

      arguments = { completion_statuses: %w[paused in_progress], sort: 'recently_added', limit: 2 }
      first_page = call_tool('get_my_library', arguments)['structuredContent']
      expect(first_page).to include('total_count' => 3, 'next_offset' => 2)

      second_page = call_tool('get_my_library', arguments.merge(offset: 2))['structuredContent']
      expect(second_page).to include('total_count' => 3, 'next_offset' => nil)

      entries = first_page['entries'] + second_page['entries']
      expect(entries.map { |entry| entry['game']['id'] }).to eq([in_progress, *paused.reverse].map(&:game_id))
      expect(entries.pluck('completion_status').uniq).to contain_exactly('paused', 'in_progress')
    end

    it 'rejects an empty, repeated, or unknown completion status list', :aggregate_failures do
      create(:game_purchase, user: member, completion_status: :paused)

      expect(call_tool('get_my_library', { completion_statuses: [] })['isError']).to be(true)
      expect(call_tool('get_my_library', { completion_statuses: %w[paused paused] })['isError']).to be(true)
      expect(call_tool('get_my_library', { completion_statuses: ['beaten'] })['isError']).to be(true)
      expect(call_tool('get_my_library', { completion_status: 'paused' })['isError']).to be(true)
      expect(call_tool('get_my_library', { completion_statuses: nil })['isError']).to be(true)
    end

    describe 'cover_size' do
      let(:game) { create(:game_with_cover, name: 'A') }

      # The URL a request returns for this size of the cover.
      def variant_url(size)
        ActiveStorage::Current.set(url_options: { protocol: 'http', host: 'www.example.com', port: nil }) { game.cover.variant(size).url }
      end

      before(:each) do
        Game::COVER_SIZES.each_key { |size| game.cover.variant(size).processed }
        create(:game_purchase, user: member, game: game)
      end

      def covers(arguments = {})
        call_tool('get_my_library', arguments)['structuredContent']['entries'].map { |entry| entry['game']['cover']&.fetch('url') }
      end

      it 'returns the small cover by default' do
        expect(covers).to eq([variant_url(:small)])
      end

      it 'returns covers in the size asked for', :aggregate_failures do
        Game::COVER_SIZES.each_key do |size|
          expect(covers(cover_size: size.to_s)).to eq([variant_url(size)])
        end
      end

      it 'rejects an unknown size' do
        expect(call_tool('get_my_library', { cover_size: 'huge' })['isError']).to be(true)
      end

      it 'returns a null cover for a game without one' do
        create(:game_purchase, user: member, game: create(:game, name: 'B'))
        expect(covers(cover_size: 'large')).to eq([variant_url(:large), nil])
      end
    end
  end

  describe 'show_my_library' do
    it 'is the only tool linked to the library view', :aggregate_failures do
      tools = mcp('tools/list')['result']['tools'].index_by { |tool| tool['name'] }
      expect(tools['show_my_library']['_meta']).to eq('ui' => { 'resourceUri' => 'ui://vglist/library' }, 'ui/resourceUri' => 'ui://vglist/library')
      expect(tools['show_my_library']['inputSchema']).to eq(tools['get_my_library']['inputSchema'].merge('properties' => tools['get_my_library']['inputSchema']['properties'].except('cover_size')))
      expect(tools.except('show_my_library', 'show_library_changes', 'import_steam_library').values.pluck('_meta').compact).to eq([])
    end

    it 'returns the same text and structured content as get_my_library' do
      create(:game_purchase, user: member, rating: 80, completion_status: :completed)
      create(:game_purchase, user: member)

      shown = call_tool('show_my_library', { sort: 'rating', limit: 1 })
      expect(shown.slice('content', 'structuredContent', 'isError')).to eq(
        call_tool('get_my_library', { sort: 'rating', limit: 1 }).slice('content', 'structuredContent', 'isError')
      )
    end

    it 'does not take cover_size, since the view shows small covers' do
      expect(call_tool('show_my_library', { cover_size: 'large' })['isError']).to be(true)
    end
  end

  describe 'library view' do
    it 'is listed as a resource' do
      resources = mcp('resources/list')['result']['resources']
      expect(resources).to contain_exactly(
        include('uri' => 'ui://vglist/library', 'mimeType' => 'text/html;profile=mcp-app'),
        include('uri' => 'ui://vglist/library-changes', 'mimeType' => 'text/html;profile=mcp-app'),
        include('uri' => 'ui://vglist/steam-import', 'mimeType' => 'text/html;profile=mcp-app')
      )
    end

    it 'serves the HTML with a CSP that allows only the image host', :aggregate_failures do
      contents = mcp('resources/read', { uri: 'ui://vglist/library' })['result']['contents']
      expect(contents.size).to eq(1)
      expect(contents.first).to include('uri' => 'ui://vglist/library', 'mimeType' => 'text/html;profile=mcp-app')
      expect(contents.first['text']).to start_with('<!DOCTYPE html>')
      expect(contents.first['_meta']).to eq('ui' => { 'csp' => { 'resourceDomains' => ['http://www.example.com'] }, 'prefersBorder' => true })
    end

    it 'inlines the shared host bridge and styles', :aggregate_failures do
      text = mcp('resources/read', { uri: 'ui://vglist/library' })['result']['contents'].first['text']
      expect(text).to include('window.VglistView = {', '--status-in-progress:')
      expect(text).not_to include('VGLIST_SHARED_JS */', 'VGLIST_SHARED_CSS */')
    end

    it 'allows the R2 public host when covers are served from R2' do
      require Rails.root.join('lib/active_storage/service/r2_service').to_s
      service = instance_double(ActiveStorage::Service::R2Service, public_host: 'https://files.vglist.co')
      allow(ActiveStorage::Blob).to receive(:service).and_return(service)

      contents = mcp('resources/read', { uri: 'ui://vglist/library' })['result']['contents']
      expect(contents.first.dig('_meta', 'ui', 'csp', 'resourceDomains')).to eq(['https://files.vglist.co'])
    end

    it 'needs a token' do
      mcp('resources/read', { uri: 'ui://vglist/library' }, token: nil)
      expect(response).to have_http_status(:unauthorized)
    end

    it 'reports unknown resources as an error' do
      expect(mcp('resources/read', { uri: 'ui://vglist/nope' })['error']['code']).to eq(-32_602)
    end
  end

  describe 'Steam import view' do
    it 'is linked from import_steam_library' do
      tool = mcp('tools/list')['result']['tools'].find { |t| t['name'] == 'import_steam_library' }
      expect(tool['_meta']).to eq('ui' => { 'resourceUri' => 'ui://vglist/steam-import' }, 'ui/resourceUri' => 'ui://vglist/steam-import')
    end

    it 'serves the HTML with the shared host bridge and the image host CSP', :aggregate_failures do
      contents = mcp('resources/read', { uri: 'ui://vglist/steam-import' })['result']['contents']
      expect(contents.size).to eq(1)
      expect(contents.first).to include('uri' => 'ui://vglist/steam-import', 'mimeType' => 'text/html;profile=mcp-app')
      expect(contents.first['text']).to start_with('<!DOCTYPE html>').and include('window.VglistView = {', '--status-in-progress:')
      expect(contents.first['text']).not_to include('VGLIST_SHARED_JS */', 'VGLIST_SHARED_CSS */')
      expect(contents.first.dig('_meta', 'ui', 'csp', 'resourceDomains')).to eq(['http://www.example.com'])
    end
  end

  describe 'show_library_changes' do
    it 'is linked to the library changes view and only reads', :aggregate_failures do
      tool = mcp('tools/list')['result']['tools'].find { |candidate| candidate['name'] == 'show_library_changes' }
      expect(tool['_meta']).to eq('ui' => { 'resourceUri' => 'ui://vglist/library-changes' }, 'ui/resourceUri' => 'ui://vglist/library-changes')
      expect(tool['annotations']).to include('readOnlyHint' => true, 'destructiveHint' => false)
    end

    it 'returns the full entries in the order given, marked added or updated', :aggregate_failures do
      platform = create(:platform)
      added = create(:game_purchase, user: member, completion_status: :in_progress, platforms: [platform], comments: 'secret review')
      updated = create(:game_purchase, user: member, rating: 70, replay_count: 2, start_date: '2026-01-02')
      create(:game_purchase, user: member)

      result = call_tool('show_library_changes', { added_game_ids: [added.game_id], updated_game_ids: [updated.game_id] })
      entries = result['structuredContent']['entries']

      expect(result['isError']).to be_falsey
      expect(entries.map { |entry| [entry['game']['id'], entry['change']] }).to eq([[added.game_id, 'added'], [updated.game_id, 'updated']])
      expect(entries.first).to include('completion_status' => 'in_progress', 'platforms' => [{ 'id' => platform.id, 'name' => platform.name }], 'has_review' => true)
      expect(entries.first).not_to have_key('review')
      expect(entries.second).to include('rating' => 70, 'replay_count' => 2, 'start_date' => '2026-01-02')
      expect(result['structuredContent']['not_in_library']).to eq([])
      expect(result.to_json).not_to include('secret review')
    end

    it 'counts a game that was both added and updated as added' do
      entry = create(:game_purchase, user: member)
      result = call_tool('show_library_changes', { added_game_ids: [entry.game_id], updated_game_ids: [entry.game_id] })
      expect(result['structuredContent']['entries'].pluck('change')).to eq(['added'])
    end

    it "never shows another user's entries, listing those games as not in the library", :aggregate_failures do
      theirs = create(:game_purchase, user: create(:user), rating: 10)
      result = call_tool('show_library_changes', { updated_game_ids: [theirs.game_id, 0] })
      expect(result['structuredContent']).to eq('entries' => [], 'not_in_library' => [theirs.game_id, 0])
    end

    it 'needs at least one game and at most 50', :aggregate_failures do
      expect(call_tool('show_library_changes', {})['isError']).to be(true)
      expect(call_tool('show_library_changes', { added_game_ids: [], updated_game_ids: [] })['isError']).to be(true)
      expect(call_tool('show_library_changes', { added_game_ids: (1..30).to_a, updated_game_ids: (31..51).to_a })['isError']).to be(true)
      expect(call_tool('show_library_changes', { added_game_ids: (1..51).to_a })['isError']).to be(true)
    end

    it 'serves its view with the shared bridge inlined', :aggregate_failures do
      contents = mcp('resources/read', { uri: 'ui://vglist/library-changes' })['result']['contents'].first
      expect(contents).to include('uri' => 'ui://vglist/library-changes', 'mimeType' => 'text/html;profile=mcp-app')
      expect(contents['_meta']).to eq('ui' => { 'csp' => { 'resourceDomains' => ['http://www.example.com'] }, 'prefersBorder' => true })
      expect(contents['text']).to include('window.VglistView = {', 'show_library_changes')
      expect(contents['text']).not_to include('VGLIST_SHARED_JS */', 'VGLIST_SHARED_CSS */')
    end
  end

  describe 'add_game_to_library' do
    let(:game) { create(:game) }
    let(:platform) { create(:platform) }

    it 'adds only the given fields' do
      result = call_tool('add_game_to_library', { game_id: game.id, rating: 80, platform_ids: [platform.id] })

      expect(result['isError']).to be(false)
      entry = member.game_purchases.find_by(game: game)
      expect(entry).to have_attributes(rating: 80, completion_status: nil, hours_played: nil, comments: '')
      expect(entry.platforms).to eq([platform])
    end

    it 'refuses to set the review', :aggregate_failures do
      result = call_tool('add_game_to_library', { game_id: game.id, comments: 'Great game' })
      expect(result['isError']).to be(true)
      expect(call_tool('add_game_to_library', { game_id: game.id, review: 'Great game' })['isError']).to be(true)

      expect(member.game_purchases.count).to eq(0)
    end

    it 'rejects games already in the library, bad IDs, and invalid values' do
      create(:game_purchase, user: member, game: game)
      expect(call_tool('add_game_to_library', { game_id: game.id })['isError']).to be(true)

      other = create(:game)
      expect(call_tool('add_game_to_library', { game_id: other.id, platform_ids: [0] })['isError']).to be(true)
      expect(call_tool('add_game_to_library', { game_id: other.id, rating: 101 })['isError']).to be(true)
    end

    it 'rejects null, since there is nothing to clear', :aggregate_failures do
      %w[completion_status rating hours_played start_date completion_date].each do |field|
        expect(call_tool('add_game_to_library', { game_id: game.id, field => nil })['isError']).to be(true)
      end

      expect(member.game_purchases.count).to eq(0)
    end

    it 'rejects a start date after the completion date' do
      result = call_tool('add_game_to_library', { game_id: game.id, start_date: '2026-02-01', completion_date: '2026-01-01' })
      expect(result['content'].first['text']).to include("can't be after completion date")
    end
  end

  describe 'update_library_entry' do
    let(:platform) { create(:platform) }
    let!(:entry) do
      create(:game_purchase, user: member, rating: 70, hours_played: 10, comments: 'keep me', platforms: [platform])
    end

    it 'moves updated_at forward', :aggregate_failures do
      travel_to(2.days.ago) { entry.update!(hours_played: 11) }
      before = call_tool('get_game', { game_id: entry.game_id })['structuredContent']['my_library_entry']['updated_at']

      result = call_tool('update_library_entry', { game_id: entry.game_id, rating: 90 })['structuredContent']
      expect(Time.iso8601(result['entry']['updated_at'])).to be > Time.iso8601(before)
      expect(result['entry']['added_at']).to eq(entry.created_at.iso8601)
    end

    it 'only changes the given fields' do
      result = call_tool('update_library_entry', { game_id: entry.game_id, completion_status: 'completed' })

      expect(result['isError']).to be(false)
      expect(entry.reload).to have_attributes(completion_status: 'completed', rating: 70, hours_played: 10, comments: 'keep me')
      expect(entry.platforms).to eq([platform])
    end

    it "rejects partial dates instead of making up the day the user didn't give", :aggregate_failures do
      ['2026-07', '--07-04', '2026-W27-6', '2026-02-30'].each do |date|
        result = call_tool('update_library_entry', { game_id: entry.game_id, completion_date: date })
        expect(result['isError']).to be(true)
        expect(result['content'].first['text']).to include('must be a full date')
      end
      expect(entry.reload.completion_date).to be_nil

      call_tool('update_library_entry', { game_id: entry.game_id, completion_date: '2026-07-04' })
      expect(entry.reload.completion_date).to eq(Date.new(2026, 7, 4))
    end

    it 'refuses to set the review', :aggregate_failures do
      result = call_tool('update_library_entry', { game_id: entry.game_id, comments: 'changed' })
      expect(result['isError']).to be(true)
      expect(call_tool('update_library_entry', { game_id: entry.game_id, review: 'changed' })['isError']).to be(true)
      expect(call_tool('update_library_entry', { game_id: entry.game_id, review: nil })['isError']).to be(true)

      expect(entry.reload.comments).to eq('keep me')
    end

    describe 'clearing fields' do
      let!(:entry) do
        create(
          :game_purchase,
          user: member,
          completion_status: :completed,
          rating: 70,
          hours_played: 10,
          replay_count: 2,
          start_date: Date.new(2026, 1, 1),
          completion_date: Date.new(2026, 2, 1),
          comments: 'keep me',
          platforms: [platform]
        )
      end

      it 'clears each clearable field on its own and leaves the rest alone', :aggregate_failures do
        cleared = []
        %w[completion_status rating hours_played start_date completion_date].each do |field|
          result = call_tool('update_library_entry', { game_id: entry.game_id, clear: [field] })
          expect(result['isError']).to be(false)
          expect(result['structuredContent']['entry'][field]).to be_nil
          cleared << field

          entry.reload
          cleared.each { |cleared_field| expect(entry.public_send(cleared_field)).to be_nil }
          expect(entry).to have_attributes(replay_count: 2, comments: 'keep me')
          expect(entry.platforms).to eq([platform])
        end
      end

      it 'clears several fields at once while omitted ones stay' do
        result = call_tool('update_library_entry', { game_id: entry.game_id, clear: %w[rating completion_date] })

        expect(result['isError']).to be(false)
        expect(entry.reload).to have_attributes(
          rating: nil,
          completion_date: nil,
          completion_status: 'completed',
          hours_played: 10,
          start_date: Date.new(2026, 1, 1)
        )
      end

      it 'sets and clears different fields in one call' do
        result = call_tool('update_library_entry', { game_id: entry.game_id, rating: 90, clear: ['hours_played'] })

        expect(result['isError']).to be(false)
        expect(entry.reload).to have_attributes(rating: 90, hours_played: nil, completion_status: 'completed')
      end

      it 'rejects setting and clearing the same field' do
        result = call_tool('update_library_entry', { game_id: entry.game_id, rating: 90, clear: ['rating'] })

        expect(result['isError']).to be(true)
        expect(entry.reload.rating).to eq(70)
      end

      it 'clears platforms with an empty list' do
        expect(call_tool('update_library_entry', { game_id: entry.game_id, platform_ids: [] })['isError']).to be(false)
        expect(entry.reload.platforms).to be_empty
      end

      # Some models send null for optional arguments they mean to leave out,
      # so null must never clear anything.
      it 'rejects null for every field', :aggregate_failures do
        %w[completion_status rating hours_played replay_count start_date completion_date platform_ids store_ids clear].each do |field|
          expect(call_tool('update_library_entry', { game_id: entry.game_id, field => nil })['isError']).to be(true)
        end
        expect(entry.reload).to have_attributes(rating: 70, hours_played: 10, completion_status: 'completed', replay_count: 2)
        expect(entry.platforms).to eq([platform])
      end

      it 'rejects null alongside a real change and changes nothing' do
        result = call_tool('update_library_entry', { game_id: entry.game_id, rating: 90, hours_played: nil, start_date: nil })

        expect(result['isError']).to be(true)
        expect(entry.reload).to have_attributes(rating: 70, hours_played: 10, start_date: Date.new(2026, 1, 1))
      end

      it 'only clears the clearable fields', :aggregate_failures do
        %w[comments replay_count platform_ids store_ids game_id].each do |field|
          expect(call_tool('update_library_entry', { game_id: entry.game_id, clear: [field] })['isError']).to be(true)
        end
        expect(entry.reload).to have_attributes(comments: 'keep me', replay_count: 2)
        expect(entry.platforms).to eq([platform])
      end

      it 'still refuses to clear the review', :aggregate_failures do
        expect(call_tool('update_library_entry', { game_id: entry.game_id, comments: nil })['isError']).to be(true)
        expect(call_tool('update_library_entry', { game_id: entry.game_id, comments: '' })['isError']).to be(true)
        expect(entry.reload.comments).to eq('keep me')
      end

      it 'treats an empty clear list as no change' do
        result = call_tool('update_library_entry', { game_id: entry.game_id, clear: [] })

        expect(result['isError']).to be(true)
        expect(result['content'].first['text']).to include('at least one field')
      end

      it 'advertises no nullable fields, and clear only on update', :aggregate_failures do
        tools = mcp('tools/list')['result']['tools'].index_by { |tool| tool['name'] }
        update_properties = tools['update_library_entry']['inputSchema']['properties']
        add_properties = tools['add_game_to_library']['inputSchema']['properties']

        expect(update_properties['rating']['type']).to eq('integer')
        expect(update_properties['completion_status']['enum']).not_to include(nil)
        expect(update_properties['clear']['items']['enum']).to eq(%w[completion_status rating hours_played start_date completion_date])
        expect(add_properties).not_to have_key('clear')
      end
    end

    it "can't change another user's entry" do
      other = create(:game_purchase, user: create(:user), rating: 10)
      result = call_tool('update_library_entry', { game_id: other.game_id, rating: 90 })

      expect(result['isError']).to be(true)
      expect(other.reload.rating).to eq(10)
    end
  end

  it 'rejects numbers too big for the database as tool errors', :aggregate_failures do
    entry = create(:game_purchase, user: member)

    expect(call_tool('update_library_entry', { game_id: entry.game_id, replay_count: 3_000_000_000 })).to include('isError' => true)
    expect(call_tool('get_my_library', { offset: 10**20 })).to include('isError' => true)
  end

  describe 'remove_game_from_library' do
    it 'removes an entry from my library' do
      entry = create(:game_purchase, user: member)
      result = call_tool('remove_game_from_library', { game_id: entry.game_id })

      expect(result['isError']).to be(false)
      expect(GamePurchase.exists?(entry.id)).to be(false)
    end

    it "can't remove another user's entry" do
      other = create(:game_purchase, user: create(:user))
      result = call_tool('remove_game_from_library', { game_id: other.game_id })

      expect(result['isError']).to be(true)
      expect(GamePurchase.exists?(other.id)).to be(true)
    end
  end

  describe 'import_steam_library' do
    let(:steam_games) do
      [
        { appid: 10, name: 'Counter-Strike', playtime_forever: 600, img_icon_url: 'abc' },
        { appid: 20, name: 'Team Fortress Classic', playtime_forever: 120, img_icon_url: 'def' },
        { appid: 99, name: 'Unknown Game', playtime_forever: 30, img_icon_url: 'ghi' }
      ]
    end
    let(:counter_strike) { create(:game, name: 'Counter-Strike') }
    let(:team_fortress) { create(:game, name: 'Team Fortress Classic') }

    around(:each) do |example|
      with_environment('STEAM_WEB_API_KEY' => 'foo') { example.run }
    end

    before(:each) do
      create(:steam_app_id, app_id: 10, game: counter_strike)
      create(:steam_app_id, app_id: 20, game: team_fortress)
      stub_request(:get, /api\.steampowered\.com/).to_return(status: 200, body: { response: { games: steam_games } }.to_json)
    end

    context 'with a connected Steam account' do
      let!(:external_account) do
        create(:external_account, user: member, steam_profile_url: 'https://steamcommunity.com/id/secret-steam-name/')
      end
      let!(:existing_entry) { create(:game_purchase, user: member, game: team_fortress, hours_played: 1) }

      it 'adds new games and updates hours played by default', :aggregate_failures do
        result = call_tool('import_steam_library')
        content = result['structuredContent']

        expect(result['isError']).to be(false)
        expect(content).to include('added_count' => 1, 'updated_count' => 1, 'unmatched_count' => 1)
        expect(content['added_games']).to contain_exactly(include('id' => counter_strike.id, 'hours_played' => 10.0))
        expect(content['updated_games']).to contain_exactly(include('id' => team_fortress.id, 'hours_played' => 2.0, 'previous_hours_played' => 1.0))
        expect(content['unmatched_games']).to eq([{ 'name' => 'Unknown Game', 'steam_app_id' => 99 }])
        expect(existing_entry.reload.hours_played).to eq(2)
      end

      it 'lists the most-played games first, with their covers', :aggregate_failures do
        half_life = create(:game, :cover, name: 'Half-Life')
        create(:steam_app_id, app_id: 30, game: half_life)
        games = steam_games + [{ appid: 30, name: 'Half-Life', playtime_forever: 1200, img_icon_url: 'jkl' }]
        stub_request(:get, /api\.steampowered\.com/).to_return(status: 200, body: { response: { games: games } }.to_json)

        added = call_tool('import_steam_library')['structuredContent']['added_games']

        expect(added.pluck('name')).to eq(['Half-Life', 'Counter-Strike'])
        expect(added.first['cover']).to include('url' => a_string_including('/rails/active_storage/'))
        expect(added.last['cover']).to be_nil
      end

      it 'keeps existing hours played when update_hours_played is false', :aggregate_failures do
        result = call_tool('import_steam_library', { update_hours_played: false })

        expect(result['structuredContent']).to include('added_count' => 1, 'updated_count' => 0)
        expect(existing_entry.reload.hours_played).to eq(1)
      end

      it 'never exposes the Steam account', :aggregate_failures do
        tools = mcp('tools/list')['result']['tools']
        result = call_tool('import_steam_library')

        [tools.to_json, result.to_json].each do |json|
          expect(json).not_to include('secret-steam-name')
          expect(json).not_to include(external_account.steam_id.to_s)
        end
      end

      it "returns an error when Steam doesn't return any games" do
        stub_request(:get, /api\.steampowered\.com/).to_return(status: 200, body: { response: {} }.to_json)

        expect(call_tool('import_steam_library')).to include('isError' => true)
      end

      it 'returns an error when another import is still running', :aggregate_failures do
        service = instance_double(SteamImportService)
        allow(service).to receive(:call).and_raise(SteamImportService::AlreadyRunningError)
        allow(SteamImportService).to receive(:new).and_return(service)

        result = call_tool('import_steam_library')

        expect(result['isError']).to be(true)
        expect(result['content'].first['text']).to include('already running')
      end

      it 'returns an error when the Steam API fails' do
        stub_request(:get, /api\.steampowered\.com/).to_return(status: 500)

        expect(call_tool('import_steam_library')).to include('isError' => true)
      end
    end

    it "returns an error without calling Steam when the user hasn't connected Steam", :aggregate_failures do
      result = call_tool('import_steam_library')

      expect(result['isError']).to be(true)
      expect(result['content'].first['text']).to include("haven't connected a Steam account")
      expect(a_request(:get, /api\.steampowered\.com/)).not_to have_been_made
      expect(member.game_purchases.count).to eq(0)
    end
  end

  # Admins and moderators get no extra powers through MCP: every tool works on
  # the signed-in user's own library, exactly as it would for a member.
  describe 'acting only as a member' do
    shared_examples 'a member-level MCP user' do
      let(:access_token) { create(:mcp_grant, user: user).issue_tokens![:access_token] }
      let(:other_user) { create(:confirmed_user) }
      let!(:other_entry) do
        create(:game_purchase, user: other_user, rating: 10, hours_played: 5, completion_status: :dropped, comments: 'their review')
      end
      let!(:own_entry) { create(:game_purchase, user: user) }

      it 'lists the same tools as for anyone else' do
        expect(mcp('tools/list')['result']['tools'].pluck('name')).to contain_exactly(
          'search_games', 'get_game', 'list_platforms_and_stores', 'search_series', 'list_series_games', 'get_my_library', 'show_my_library',
      'show_library_changes',
          'add_game_to_library', 'update_library_entry', 'remove_game_from_library', 'import_steam_library'
        )
      end

      it "never reads another user's library", :aggregate_failures do
        library = call_tool('get_my_library')['structuredContent']
        expect(library['entries'].map { |entry| entry['game']['id'] }).to eq([own_entry.game_id])

        shown = call_tool('show_my_library')
        expect(shown['structuredContent']['entries'].map { |entry| entry['game']['id'] }).to eq([own_entry.game_id])
        expect(shown.to_json).not_to include('their review')

        game = call_tool('get_game', { game_id: other_entry.game_id })
        expect(game['isError']).to be(false)
        expect(game.to_json).not_to include('their review')
        expect(game['structuredContent']['my_library_entry']).to be_nil

        search = call_tool('search_games', { query: other_entry.game.name })['structuredContent']['games']
        expect(search.find { |result| result['id'] == other_entry.game_id }).to include('in_my_library' => false)

        other_entry.game.update!(series: create(:series))
        series_games = call_tool('list_series_games', { series_id: other_entry.game.series_id })['structuredContent']['games']
        expect(series_games.find { |result| result['id'] == other_entry.game_id }).to include('in_my_library' => false)
      end

      it "can't change or remove another user's entry", :aggregate_failures do
        expect(call_tool('update_library_entry', { game_id: other_entry.game_id, rating: 90 })['isError']).to be(true)
        expect(call_tool('remove_game_from_library', { game_id: other_entry.game_id })['isError']).to be(true)

        expect(other_entry.reload).to have_attributes(rating: 10, hours_played: 5, completion_status: 'dropped', comments: 'their review')
      end

      it "adds a game to their own library without touching another user's entry", :aggregate_failures do
        result = call_tool('add_game_to_library', { game_id: other_entry.game_id, rating: 90 })

        expect(result['isError']).to be(false)
        expect(user.game_purchases.find_by(game_id: other_entry.game_id).rating).to eq(90)
        expect(other_entry.reload.rating).to eq(10)
        expect(other_user.game_purchases.count).to eq(1)
      end
    end

    context 'when signed in as an admin' do
      let(:user) { create(:confirmed_admin) }

      it_behaves_like 'a member-level MCP user'
    end

    context 'when signed in as a moderator' do
      let(:user) { create(:confirmed_moderator) }

      it_behaves_like 'a member-level MCP user'
    end

    context 'when signed in as a member' do
      let(:user) { create(:confirmed_user) }

      it_behaves_like 'a member-level MCP user'
    end
  end

  it 'records when the client was last used' do
    mcp('tools/list')
    expect(McpGrant.last.last_used_at).to be_present
  end
end
