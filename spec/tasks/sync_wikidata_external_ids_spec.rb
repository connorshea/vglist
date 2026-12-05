# frozen_string_literal: true

require 'rails_helper'

# vglist:wikidata:sync_external_ids (lib/tasks/wikidata_external_ids.rake)
# updates games' external IDs to match Wikidata.
RSpec.describe 'vglist:wikidata:sync_external_ids', type: :task do
  before(:each) do
    Rails.application.load_tasks unless Rake::Task.task_defined?('vglist:wikidata:sync_external_ids')
    Rake::Task['vglist:wikidata:sync_external_ids'].reenable
  end

  # Runs the task against a fake Wikidata and returns the CSV rows (without the
  # header) as arrays. Pass a StringIO as `log` to capture stderr.
  def run_task(items = {}, env: {}, log: StringIO.new, gone: [])
    fake = FakeWikidataExternalIds.new(items, gone: gone)
    allow(WikidataSparql).to receive(:query) { |sparql| fake.query(sparql) }

    original_stdout = $stdout
    original_stderr = $stderr
    $stdout = StringIO.new
    $stderr = log
    with_environment(env) { Rake::Task['vglist:wikidata:sync_external_ids'].invoke }
    $stdout.string.lines(chomp: true).drop(1).map { |line| line.split(',', -1) }
  ensure
    $stdout = original_stdout
    $stderr = original_stderr
  end

  it 'updates IDs to match Wikidata and reports them' do
    game = create(:game, name: 'Portal 2', wikidata_id: 100, igdb_id: 'wrong')

    rows = run_task({ 100 => { 'P5794' => ['portal-2'] } })

    expect(rows).to eq([['update', game.id.to_s, 'Portal 2', '100', 'igdb_id', 'wrong', 'portal-2', '', '']])
    expect(game.reload.igdb_id).to eq('portal-2')
  end

  it 'changes nothing with DRY_RUN' do
    game = create(:game, wikidata_id: 100, igdb_id: 'wrong')
    log = StringIO.new

    rows = run_task({ 100 => { 'P5794' => ['portal-2'] } }, env: { 'DRY_RUN' => '1' }, log: log)

    expect(rows.map(&:first)).to eq(['update'])
    expect(game.reload.igdb_id).to eq('wrong')
    expect(log.string).to include('DRY RUN, nothing was changed. Would have: 0 IDs added, 1 updated')
  end

  it 'only reports IDs Wikidata lacks by default' do
    game = create(:game, wikidata_id: 100, igdb_id: 'portal-2')

    expect(run_task({ 100 => {} }).map(&:first)).to eq(['missing'])
    expect(game.reload.igdb_id).to eq('portal-2')
  end

  it 'clears IDs Wikidata lacks with CLEAR_MISSING' do
    game = create(:game, wikidata_id: 100, igdb_id: 'portal-2')

    expect(run_task({ 100 => {} }, env: { 'CLEAR_MISSING' => '1' }).map(&:first)).to eq(['clear'])
    expect(game.reload.igdb_id).to be_nil
  end

  it 'leaves games with a deleted or redirected item alone' do
    game = create(:game, wikidata_id: 100, igdb_id: 'portal-2')
    log = StringIO.new

    rows = run_task({}, env: { 'CLEAR_MISSING' => '1' }, log: log, gone: [100])

    expect(rows).to eq([])
    expect(game.reload.igdb_id).to eq('portal-2')
    expect(log.string).to include('skipped 1 whose item is deleted or redirected')
  end

  it 'only syncs COLUMNS' do
    game = create(:game, wikidata_id: 100)

    rows = run_task({ 100 => { 'P5794' => ['portal-2'], 'P6278' => ['portal'] } }, env: { 'COLUMNS' => 'epic_games_store_id' })

    expect(rows.pluck(4)).to eq(['epic_games_store_id'])
    expect(game.reload.igdb_id).to be_nil
  end

  it 'works through games in chunks and says where to resume' do
    games = Array.new(3) { |i| create(:game, wikidata_id: 100 + i) }
    log = StringIO.new

    rows = run_task({ 100 => { 'P5794' => ['a'] }, 101 => {}, 102 => { 'P5794' => ['c'] } }, env: { 'CHUNK_SIZE' => '2' }, log: log)

    expect(rows.map { |row| row[1].to_i }).to eq([games[0].id, games[2].id])
    expect(log.string).to include("To resume from here, rerun with MIN_ID=#{games[1].id + 1}.")
  end

  it 'limits the run to MIN_ID..MAX_ID' do
    games = Array.new(3) { |i| create(:game, wikidata_id: 100 + i) }
    items = (100..102).index_with { |id| { 'P5794' => ["game-#{id}"] } }

    rows = run_task(items, env: { 'MIN_ID' => games[1].id.to_s, 'MAX_ID' => games[1].id.to_s })

    expect(rows.map { |row| row[1].to_i }).to eq([games[1].id])
  end
end
