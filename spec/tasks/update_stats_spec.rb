# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'vglist:update:stats', type: :task do
  before(:each) do
    Rails.application.load_tasks unless Rake::Task.task_defined?('vglist:update:stats')
    ['vglist:update:stats', 'vglist:update:game_counters', 'vglist:update:resource_game_counts'].each do |name|
      Rake::Task[name].reenable
    end
  end

  def run_task
    original = $stdout
    $stdout = StringIO.new
    Rake::Task['vglist:update:stats'].invoke
    $stdout.string
  ensure
    $stdout = original
  end

  it 'records game detail coverage, counting each game once', :aggregate_failures do
    game = create(:game)
    create_list(:game_developer, 2, game: game)
    create_list(:game_genre, 2, game: game)
    create_list(:game_platform, 2, game: game)
    create(:game_publisher, game: game)
    create(:game_engine, game: game)
    other_game = create(:game)
    create(:game_publisher, game: other_game)
    create(:game_platform, game: other_game)
    create(:game)

    expect { run_task }.to change(Statistic, :count).by(1)

    expect(Statistic.last).to have_attributes(
      games: 3,
      games_with_developers: 1,
      games_with_publishers: 2,
      games_with_genres: 1,
      games_with_engines: 1,
      games_with_platforms: 2
    )
  end
end
