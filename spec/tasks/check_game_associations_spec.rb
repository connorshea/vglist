# frozen_string_literal: true

require 'rails_helper'

# vglist:wikidata:check_game_associations (lib/tasks/wikidata_associations.rake)
# prints a CSV of game associations that Wikidata doesn't have, and removes the
# ones Wikidata only has as deprecated statements.
RSpec.describe 'vglist:wikidata:check_game_associations', type: :task do
  before(:each) do
    Rails.application.load_tasks unless Rake::Task.task_defined?('vglist:wikidata:check_game_associations')
    Rake::Task['vglist:wikidata:check_game_associations'].reenable
    create(:game_platform, game: game, platform: platform)
    create(:game_platform, game: game, platform: deprecated_platform)
    create(:game_genre, game: game, genre: genre)
    allow(WikidataSparql).to receive(:query).and_return(
      [
        value_row(100, 'P400', 501),
        value_row(100, 'P400', 502, rank: 'DeprecatedRank'),
        value_row(100, 'P136', 601)
      ]
    )
  end

  # Returns the CSV the task writes to stdout, discarding the progress bar and
  # summary on stderr.
  def run_task
    original_stdout = $stdout
    original_stderr = $stderr
    $stdout = StringIO.new
    $stderr = StringIO.new
    Rake::Task['vglist:wikidata:check_game_associations'].invoke
    $stdout.string
  ensure
    $stdout = original_stdout
    $stderr = original_stderr
  end

  def value_row(item, property, value, rank: 'NormalRank')
    {
      item: "http://www.wikidata.org/entity/Q#{item}",
      property: property,
      value: "http://www.wikidata.org/entity/Q#{value}",
      rank: "http://wikiba.se/ontology##{rank}"
    }
  end

  let(:game) { create(:game, name: 'Doom, The', wikidata_id: 100) }
  let(:platform) { create(:platform, name: 'Wrong', wikidata_id: 500) }
  let(:deprecated_platform) { create(:platform, name: 'Remaster Only', wikidata_id: 502) }
  let(:genre) { create(:genre, name: 'Shooter', wikidata_id: 600) }

  it 'removes deprecated associations, keeps missing ones, and prints them as CSV' do
    expect(run_task.lines(chomp: true)).to contain_exactly(
      'association,game_id,game_name,game_wikidata_id,record_id,record_name,record_wikidata_id,wikidata_values,deprecated,action',
      "platforms,#{game.id},\"Doom, The\",100,#{platform.id},Wrong,500,1,false,kept",
      "platforms,#{game.id},\"Doom, The\",100,#{deprecated_platform.id},Remaster Only,502,1,true,removed",
      "genres,#{game.id},\"Doom, The\",100,#{genre.id},Shooter,600,1,false,kept"
    )
    expect(game.platforms.pluck(:id)).to eq([platform.id])
    expect(game.genres.pluck(:id)).to eq([genre.id])
  end

  it 'removes nothing with DRY_RUN' do
    rows = with_environment('DRY_RUN' => '1') { run_task }.lines(chomp: true)

    expect(rows).to include(a_string_ending_with('Remaster Only,502,1,true,would_remove'))
    expect(game.platforms.pluck(:id)).to contain_exactly(platform.id, deprecated_platform.id)
  end

  it 'stops removing at MAX_REMOVALS' do
    rows = with_environment('MAX_REMOVALS' => '0') { run_task }.lines(chomp: true)

    expect(rows).to include(a_string_ending_with('Remaster Only,502,1,true,limit'))
    expect(game.platforms.pluck(:id)).to contain_exactly(platform.id, deprecated_platform.id)
  end

  it 'limits the check to ASSOCIATIONS' do
    rows = with_environment('ASSOCIATIONS' => 'genres') { run_task }.lines(chomp: true).drop(1)

    expect(rows.map { |row| row.split(',').first }).to eq(['genres'])
    expect(game.platforms.pluck(:id)).to contain_exactly(platform.id, deprecated_platform.id)
  end
end
