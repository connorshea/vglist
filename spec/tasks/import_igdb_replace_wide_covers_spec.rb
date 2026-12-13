# frozen_string_literal: true

require 'rails_helper'

# import:igdb:replace_wide_covers (lib/tasks/import/igdb_wide_covers.rake)
# swaps square or wide covers for the game's portrait IGDB cover.
RSpec.describe 'import:igdb:replace_wide_covers', type: :task do
  include EnvHelper

  def jpeg(width, height)
    Vips::Image.black(width, height).write_to_buffer('.jpg')
  end

  def game_with_cover(width, height)
    game = create(:game, igdb_id: "game-#{SecureRandom.hex(4)}")
    game.cover.attach(io: StringIO.new(jpeg(width, height)), filename: 'cover.jpg', content_type: 'image/jpeg',
                      metadata: { analyzed: true, width: width, height: height })
    game.reload
  end

  before(:each) do
    Rails.application.load_tasks unless Rake::Task.task_defined?('import:igdb:replace_wide_covers')
    Rake::Task['import:igdb:replace_wide_covers'].reenable
    allow(Addrinfo).to receive(:getaddrinfo).and_return([Addrinfo.ip('93.184.216.34')])
    allow_any_instance_of(IgdbClient).to receive(:sleep) # rubocop:disable RSpec/AnyInstance
    allow_any_instance_of(IgdbCoverReplacement).to receive(:sleep) # rubocop:disable RSpec/AnyInstance

    stub_request(:post, %r{id\.twitch\.tv/oauth2/token})
      .to_return(status: 200, body: { access_token: 'token' }.to_json)
    stub_request(:get, %r{images\.igdb\.com/igdb/image/upload/t_original/})
      .to_return(status: 200, body: jpeg(30, 40), headers: { 'Content-Type' => 'image/jpeg' })
  end

  def stub_igdb(covers)
    stub_request(:post, 'https://api.igdb.com/v4/games').to_return(
      status: 200,
      body: covers.map do |game, (width, height)|
        { id: 1, slug: game.igdb_id, cover: { url: "//images.igdb.com/igdb/image/upload/t_thumb/#{game.igdb_id}.jpg", width: width, height: height } }
      end.to_json
    )
  end

  # Runs the task and returns the CSV rows (without the header) as hashes.
  def run_task(env: {}, log: StringIO.new)
    original_stdout = $stdout
    original_stderr = $stderr
    $stdout = StringIO.new
    $stderr = log
    with_environment(env) { Rake::Task['import:igdb:replace_wide_covers'].invoke }
    header, *rows = $stdout.string.lines(chomp: true).map { |line| line.split(',', -1) }
    rows.map { |row| header.zip(row).to_h }
  ensure
    $stdout = original_stdout
    $stderr = original_stderr
  end

  it 'replaces wide covers and reports every wide or square one', :aggregate_failures do
    replaced = game_with_cover(100, 50)
    kept = game_with_cover(50, 50)
    game_with_cover(50, 100)
    stub_igdb(replaced => [300, 400], kept => [400, 300])
    log = StringIO.new

    rows = run_task(log: log)

    expect(rows.map { |row| row.values_at('action', 'game_id') }).to contain_exactly(
      ['replaced', replaced.id.to_s], ['igdb_not_portrait', kept.id.to_s]
    )
    expect(rows.first.keys).not_to include('old_blob_id')
    expect(replaced.reload.cover.filename.to_s).to eq("#{replaced.id}_from_igdb.jpg")
    expect(kept.reload.cover.filename.to_s).to eq('cover.jpg')
    expect(log.string).to include('Checked 3 games with an IGDB ID and a cover; 2 covers are square or wide.')
    expect(log.string).to include("Replaced 1 covers with IGDB's")
  end

  it 'changes nothing with DRY_RUN' do
    game = game_with_cover(100, 50)
    stub_igdb(game => [300, 400])
    log = StringIO.new

    rows = run_task(env: { 'DRY_RUN' => '1' }, log: log)

    expect(rows.pluck('action')).to eq(['replace'])
    expect(game.reload.cover.filename.to_s).to eq('cover.jpg')
    expect(log.string).to include("DRY RUN, nothing was changed. Would have replaced 1 covers with IGDB's.")
  end

  it 'stops before changing anything when MIN_RATIO is not a number more than 1', :aggregate_failures do
    game = game_with_cover(100, 50)
    stub_igdb(game => [300, 400])

    %w[abc 0.9 1].each do |ratio|
      Rake::Task['import:igdb:replace_wide_covers'].reenable
      expect { run_task(env: { 'MIN_RATIO' => ratio }) }.to raise_error(SystemExit)
    end
    expect(game.reload.cover.filename.to_s).to eq('cover.jpg')
    expect(a_request(:post, 'https://api.igdb.com/v4/games')).not_to have_been_made
  end

  it 'limits the run to MIN_ID..MAX_ID and says where to resume' do
    games = Array.new(3) { game_with_cover(100, 50) }
    stub_igdb(games.index_with { [300, 400] })
    log = StringIO.new

    rows = run_task(env: { 'DRY_RUN' => '1', 'MIN_ID' => games.second.id.to_s, 'MAX_ID' => games.second.id.to_s }, log: log)

    expect(rows.pluck('game_id')).to eq([games.second.id.to_s])
    expect(log.string).to include("rerun with MIN_ID=#{games.second.id + 1}")
  end
end
