# frozen_string_literal: true

require 'rails_helper'

RSpec.describe WikidataExternalIdSync do
  def stub_wikidata(items = {}, gone = [], untyped = [])
    fake = FakeWikidataExternalIds.new(items, gone: gone, untyped: untyped)
    allow(WikidataSparql).to receive(:query) { |sparql| fake.query(sparql) }
    fake
  end

  def plan(**options)
    sync = described_class.new(**options)
    results = []
    sync.each_chunk { |chunk, _last_id, _size| results.concat(chunk) }
    results
  end

  def summary(results)
    results.map { |result| [result.action, result.column, result.old_value, result.new_value] }
  end

  it 'plans updates for IDs that differ from Wikidata and adds missing ones' do
    game = create(:game, name: 'Portal 2', wikidata_id: 100, igdb_id: 'wrong', mobygames_id: 5)
    stub_wikidata(100 => { 'P5794' => ['portal-2'], 'P11688' => ['5'], 'P6278' => ['portal'] })

    results = plan

    expect(summary(results)).to contain_exactly(
      [:update, :igdb_id, 'wrong', 'portal-2'],
      [:add, :epic_games_store_id, nil, 'portal']
    )
    expect(results.first.to_h).to include(game_id: game.id, game_name: 'Portal 2', wikidata_id: 100)
  end

  it 'only takes "game/" GOG.com IDs and "Games/" Giant Bomb IDs' do
    create(:game, wikidata_id: 100)
    stub_wikidata(100 => { 'P2725' => ['movie/foo', 'game/portal_2'], 'P14470' => ['Characters/GLaDOS'] })

    expect(summary(plan)).to eq([[:add, :gog_id, nil, 'portal_2']])
  end

  it 'prefers preferred-rank values over normal-rank ones' do
    create(:game, wikidata_id: 100, igdb_id: 'old')
    stub_wikidata(100 => { 'P5794' => ['old', ['new', :preferred]] })

    expect(summary(plan)).to eq([[:update, :igdb_id, 'old', 'new']])
  end

  it "keeps vglist's value when it's one of several best-rank values" do
    create(:game, wikidata_id: 100, igdb_id: 'one')
    stub_wikidata(100 => { 'P5794' => %w[one two] })

    expect(plan).to eq([])
  end

  it "reports several best-rank values as ambiguous when vglist's isn't one of them" do
    create(:game, wikidata_id: 100, igdb_id: 'zero')
    stub_wikidata(100 => { 'P5794' => %w[one two] })

    expect(summary(plan)).to eq([[:ambiguous, :igdb_id, 'zero', 'one | two']])
  end

  it 'reports IDs Wikidata has no value for as missing, or clears them with clear_missing' do
    game = create(:game, wikidata_id: 100, igdb_id: 'portal-2')
    create(:steam_app_id, game: game, app_id: 620)
    stub_wikidata(100 => {})

    expect(summary(plan)).to contain_exactly([:missing, :igdb_id, 'portal-2', nil], [:missing, :steam_app_ids, 620, nil])
    expect(summary(plan(clear_missing: true))).to contain_exactly(
      [:clear, :igdb_id, 'portal-2', nil], [:clear, :steam_app_ids, 620, nil]
    )
  end

  it 'skips games whose item is deleted or redirected' do
    create(:game, wikidata_id: 100, igdb_id: 'portal-2')
    create(:game, wikidata_id: 101, igdb_id: 'half-life')
    stub_wikidata({ 101 => { 'P5794' => ['half-life'] } }, [100])

    sync = described_class.new
    results = []
    sync.each_chunk { |chunk, _last_id, _size| results.concat(chunk) }

    expect(results).to eq([])
    expect(sync.skipped_count).to eq(1)
  end

  it 'skips items that still have external IDs but no "instance of" statement' do
    create(:game, wikidata_id: 100, igdb_id: 'portal-2', mobygames_id: 5)
    stub_wikidata({ 100 => { 'P5794' => ['portal-2'] } }, [], [100])

    expect(plan(clear_missing: true)).to eq([])
  end

  it 'reports a malformed integer ID as invalid instead of missing' do
    create(:game, wikidata_id: 100, mobygames_id: 5)
    stub_wikidata(100 => { 'P11688' => ['0'] })

    expect(plan(clear_missing: true).map(&:action)).to eq([:invalid])
  end

  it "doesn't remove Steam app IDs when one of Wikidata's is malformed" do
    game = create(:game, wikidata_id: 100)
    create(:steam_app_id, game: game, app_id: 1)
    stub_wikidata(100 => { 'P1733' => ['abc'] })

    expect(summary(plan)).to eq([[:invalid, :steam_app_ids, nil, 'abc']])
  end

  it 'refuses to trust a chunk where most items look gone' do
    Array.new(10) { |i| create(:game, wikidata_id: 100 + i) }
    stub_wikidata((100..103).index_with { {} })

    expect { plan }.to raise_error(described_class::SuspiciousResultError)
  end

  it 'reports a value another game already has as a conflict' do
    other = create(:game, wikidata_id: 200, igdb_id: 'portal-2')
    create(:game, wikidata_id: 100, igdb_id: 'portal')
    stub_wikidata(100 => { 'P5794' => ['portal-2'] }, 200 => { 'P5794' => ['portal-2'] })

    results = plan

    expect(summary(results)).to eq([[:conflict, :igdb_id, 'portal', 'portal-2']])
    expect(results.first.other_game_id).to eq(other.id)
  end

  it 'reports the second of two games given the same value as a conflict' do
    first = create(:game, wikidata_id: 100)
    create(:game, wikidata_id: 101)
    stub_wikidata(100 => { 'P5794' => ['portal-2'] }, 101 => { 'P5794' => ['portal-2'] })

    results = plan(chunk_size: 1)

    expect(results.map(&:action)).to eq(%i[add conflict])
    expect(results.last.other_game_id).to eq(first.id)
  end

  it "doesn't treat GOG.com IDs, which aren't unique, as conflicts" do
    create(:game, wikidata_id: 200, gog_id: 'portal_2')
    create(:game, wikidata_id: 100)
    stub_wikidata(100 => { 'P2725' => ['game/portal_2'] }, 200 => { 'P2725' => ['game/portal_2'] })

    expect(summary(plan)).to eq([[:add, :gog_id, nil, 'portal_2']])
  end

  it 'reports Wikidata values that fail validation as invalid' do
    create(:game, wikidata_id: 100)
    stub_wikidata(100 => { 'P5794' => ['Not An IGDB Slug'] })

    results = plan

    expect(results.map(&:action)).to eq([:invalid])
    expect(results.first.error).to include('Igdb')
  end

  it "adds Steam app IDs from Wikidata and reports or removes ones it doesn't list" do
    game = create(:game, wikidata_id: 100)
    create(:steam_app_id, game: game, app_id: 1)
    create(:steam_app_id, game: game, app_id: 2)
    stub_wikidata(100 => { 'P1733' => ['2', ['3', :preferred]] })

    expect(summary(plan)).to contain_exactly([:add, :steam_app_ids, nil, 3], [:missing, :steam_app_ids, 1, nil])
    expect(summary(plan(clear_missing: true))).to contain_exactly(
      [:add, :steam_app_ids, nil, 3], [:remove, :steam_app_ids, 1, nil]
    )
  end

  it 'reports blocklisted and taken Steam app IDs' do
    other = create(:game, wikidata_id: 200)
    create(:steam_app_id, game: other, app_id: 5)
    create(:steam_blocklist, steam_app_id: 6)
    create(:game, wikidata_id: 100)
    stub_wikidata(100 => { 'P1733' => %w[5 6] }, 200 => { 'P1733' => ['5'] })

    expect(summary(plan)).to contain_exactly([:conflict, :steam_app_ids, nil, 5], [:blocklisted, :steam_app_ids, nil, 6])
  end

  it "doesn't remove a game's Steam app IDs when one Wikidata lists can't be added" do
    other = create(:game, wikidata_id: 200)
    create(:steam_app_id, game: other, app_id: 5)
    game = create(:game, wikidata_id: 100)
    create(:steam_app_id, game: game, app_id: 1)
    stub_wikidata(100 => { 'P1733' => %w[5 6] }, 200 => { 'P1733' => ['5'] })

    expect(summary(plan(clear_missing: true))).to contain_exactly(
      [:conflict, :steam_app_ids, nil, 5], [:add, :steam_app_ids, nil, 6], [:missing, :steam_app_ids, 1, nil]
    )
  end

  it 'only syncs the given columns' do
    create(:game, wikidata_id: 100)
    fake = stub_wikidata(100 => { 'P5794' => ['portal-2'], 'P6278' => ['portal'] })

    expect(summary(plan(columns: [:igdb_id]))).to eq([[:add, :igdb_id, nil, 'portal-2']])
    expect(fake.queries.last).not_to include('P6278')
  end

  it 'rejects an empty list of columns' do
    expect { described_class.new(columns: []) }.to raise_error(ArgumentError, /No columns/)
  end

  it 'leaves out deprecated statements in the query' do
    create(:game, wikidata_id: 100)
    fake = stub_wikidata(100 => {})
    plan

    expect(fake.queries.last).to include('FILTER(?rank != wikibase:DeprecatedRank)')
  end

  describe '#apply!' do
    def apply_all(**options)
      sync = described_class.new(**options)
      sync.each_chunk { |results, _last_id, _size| results.each { |result| sync.apply!(result) } }
    end

    it 'writes planned changes to columns' do
      game = create(:game, wikidata_id: 100, igdb_id: 'wrong', mobygames_id: 5)
      stub_wikidata(100 => { 'P5794' => ['portal-2'], 'P6278' => ['portal'] })

      apply_all(clear_missing: true)

      expect(game.reload.attributes.slice('igdb_id', 'epic_games_store_id', 'mobygames_id')).to eq(
        'igdb_id' => 'portal-2', 'epic_games_store_id' => 'portal', 'mobygames_id' => nil
      )
    end

    it 'adds and removes Steam app IDs' do
      game = create(:game, wikidata_id: 100)
      create(:steam_app_id, game: game, app_id: 1)
      stub_wikidata(100 => { 'P1733' => ['2'] })

      apply_all(clear_missing: true)

      expect(game.steam_app_ids.pluck(:app_id)).to eq([2])
    end

    it "doesn't overwrite a value that changed since planning" do
      game = create(:game, wikidata_id: 100, igdb_id: 'wrong')
      stub_wikidata(100 => { 'P5794' => ['portal-2'] })
      sync = described_class.new
      results = []
      sync.each_chunk { |chunk, _last_id, _size| results.concat(chunk) }

      game.update!(igdb_id: 'edited')

      expect(sync.apply!(results.first).action).to eq(:skipped)
      expect(game.reload.igdb_id).to eq('edited')
    end

    it "doesn't write values fetched for a Wikidata ID the game no longer has" do
      game = create(:game, wikidata_id: 100)
      stub_wikidata(100 => { 'P5794' => ['portal-2'] })
      sync = described_class.new
      results = []
      sync.each_chunk { |chunk, _last_id, _size| results.concat(chunk) }

      game.update!(wikidata_id: 101)

      expect(sync.apply!(results.first).action).to eq(:skipped)
      expect(game.reload.igdb_id).to be_nil
    end

    it 'skips a Steam app ID that was already added' do
      game = create(:game, wikidata_id: 100)
      stub_wikidata(100 => { 'P1733' => ['2'] })
      sync = described_class.new
      results = []
      sync.each_chunk { |chunk, _last_id, _size| results.concat(chunk) }

      create(:steam_app_id, game: game, app_id: 2)

      expect(sync.apply!(results.first).action).to eq(:skipped)
    end

    it 'frees a value for later chunks when the write fails' do
      first = create(:game, wikidata_id: 100)
      second = create(:game, wikidata_id: 101)
      stub_wikidata(100 => { 'P5794' => ['portal-2'] }, 101 => { 'P5794' => ['portal-2'] })
      sync = described_class.new(chunk_size: 1)
      actions = []
      sync.each_chunk do |results, _last_id, _size|
        first.update!(igdb_id: 'edited') if results.first.game_id == first.id
        actions.concat(results.map { |result| sync.apply!(result).action })
      end

      expect(actions).to eq(%i[skipped add])
      expect(second.reload.igdb_id).to eq('portal-2')
    end

    it 'turns a failed write into an error' do
      game = create(:game, wikidata_id: 100)
      stub_wikidata(100 => { 'P5794' => ['portal-2'] })
      sync = described_class.new
      results = []
      sync.each_chunk { |chunk, _last_id, _size| results.concat(chunk) }

      create(:game, wikidata_id: 200, igdb_id: 'portal-2')
      result = sync.apply!(results.first)

      expect(result.action).to eq(:error)
      expect(result.error).to include('Igdb')
      expect(game.reload.igdb_id).to be_nil
    end
  end
end
