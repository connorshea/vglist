# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'vglist:unmatched_games:clean', type: :task do
  before(:each) do
    Rails.application.load_tasks unless Rake::Task.task_defined?('vglist:unmatched_games:clean')
    Rake::Task['vglist:unmatched_games:clean'].reenable
  end

  def run_task
    original = $stdout
    $stdout = StringIO.new
    Rake::Task['vglist:unmatched_games:clean'].invoke
    $stdout.string
  ensure
    $stdout = original
  end

  it 'removes unmatched games whose Steam app ID now belongs to a game' do
    create(:steam_app_id, app_id: 123_456)
    matched = create_list(:unmatched_game, 2, external_service_id: '123456')

    run_task

    expect(UnmatchedGame.where(id: matched.map(&:id))).to be_empty
  end

  it 'removes unmatched games whose Steam app ID is blocklisted' do
    create(:steam_blocklist, steam_app_id: 654_321)
    blocklisted = create(:unmatched_game, external_service_id: '654321')

    run_task

    expect(UnmatchedGame.exists?(blocklisted.id)).to be(false)
  end

  it 'keeps unmatched games that are still unmatched' do
    create(:steam_app_id, app_id: 123_456)
    unmatched = create(:unmatched_game, external_service_id: '999999')

    expect { run_task }.not_to change(UnmatchedGame, :count)
    expect(UnmatchedGame.exists?(unmatched.id)).to be(true)
  end

  it 'reports how many records it removed' do
    create(:steam_app_id, app_id: 123_456)
    create(:unmatched_game, external_service_id: '123456')
    create(:unmatched_game, external_service_id: '999999')

    output = run_task

    expect(output).to include('1 records removed. 1 records remaining.')
  end
end
