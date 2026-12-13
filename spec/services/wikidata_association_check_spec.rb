# frozen_string_literal: true

require 'rails_helper'

RSpec.describe WikidataAssociationCheck do
  # Fake Wikidata: `values` maps an item ID to { 'P400' => [value IDs], ... }.
  # A value given as [id, :deprecated] comes back as a deprecated statement;
  # the rest are normal rank. Answers for whichever items are in the query's
  # VALUES clause.
  def stub_wikidata(values)
    allow(WikidataSparql).to receive(:query) do |sparql|
      items = sparql[/VALUES \?item \{([^}]*)\}/, 1].scan(/wd:Q(\d+)/).flatten.map(&:to_i)
      items.flat_map do |item|
        values.fetch(item, {}).flat_map do |property, ids|
          ids.map do |id, rank|
            {
              item: "http://www.wikidata.org/entity/Q#{item}",
              property: property,
              value: "http://www.wikidata.org/entity/Q#{id}",
              rank: rank == :deprecated ? 'http://wikiba.se/ontology#DeprecatedRank' : 'http://wikiba.se/ontology#NormalRank'
            }
          end
        end
      end
    end
  end

  def results(**options)
    found = []
    described_class.new(**options).each_result { |result| found << result }
    found
  end

  it 'reports a platform Wikidata replaced with another one' do
    game = create(:game, name: 'Doom', wikidata_id: 100)
    wrong = create(:platform, name: 'Wrong Platform', wikidata_id: 500)
    right = create(:platform, wikidata_id: 501)
    create(:game_platform, game: game, platform: wrong)
    create(:game_platform, game: game, platform: right)
    stub_wikidata(100 => { 'P400' => [501, 502] })

    expect(results.map(&:to_h)).to eq(
      [
        {
          association: :platforms,
          game_id: game.id,
          game_name: 'Doom',
          game_wikidata_id: 100,
          record_id: wrong.id,
          record_name: 'Wrong Platform',
          record_wikidata_id: 500,
          wikidata_values: 2,
          deprecated: false
        }
      ]
    )
  end

  it 'checks genres, engines, developers, publishers and series' do
    series = create(:series, wikidata_id: 600)
    game = create(:game, wikidata_id: 100, series: series)
    create(:game_genre, game: game, genre: create(:genre, wikidata_id: 601))
    create(:game_engine, game: game, engine: create(:engine, wikidata_id: 602))
    create(:game_developer, game: game, company: create(:company, wikidata_id: 603))
    create(:game_publisher, game: game, company: create(:company, wikidata_id: 604))
    stub_wikidata(100 => { 'P136' => [1], 'P408' => [1], 'P178' => [1], 'P123' => [1], 'P179' => [1] })

    expect(results.map { |result| [result.association, result.record_wikidata_id] }).to contain_exactly(
      [:genres, 601], [:engines, 602], [:developers, 603], [:publishers, 604], [:series, 600]
    )
  end

  it 'does not report associations Wikidata has' do
    game = create(:game, wikidata_id: 100, series: create(:series, wikidata_id: 600))
    create(:game_platform, game: game, platform: create(:platform, wikidata_id: 500))
    stub_wikidata(100 => { 'P400' => [500], 'P179' => [600] })

    expect(results).to be_empty
  end

  it 'skips properties the item has no values for unless include_empty is set' do
    game = create(:game, wikidata_id: 100)
    create(:game_platform, game: game, platform: create(:platform, wikidata_id: 500))
    stub_wikidata({})

    expect(results).to be_empty
    expect(results(include_empty: true).map { |result| [result.record_wikidata_id, result.wikidata_values] }).to eq([[500, 0]])
  end

  it 'only checks the given associations' do
    game = create(:game, wikidata_id: 100)
    create(:game_platform, game: game, platform: create(:platform, wikidata_id: 500))
    create(:game_genre, game: game, genre: create(:genre, wikidata_id: 600))
    stub_wikidata(100 => { 'P400' => [1], 'P136' => [1] })

    expect(results(associations: [:genres]).map(&:association)).to eq([:genres])
  end

  it 'rejects unknown associations' do
    expect { described_class.new(associations: [:stores]) }.to raise_error(ArgumentError, /stores/)
  end

  it 'reports associations Wikidata only has as deprecated statements' do
    game = create(:game, wikidata_id: 100)
    deprecated = create(:platform, wikidata_id: 500)
    create(:game_platform, game: game, platform: deprecated)
    create(:game_platform, game: game, platform: create(:platform, wikidata_id: 501))
    stub_wikidata(100 => { 'P400' => [[500, :deprecated], 501] })

    expect(results.map { |result| [result.record_wikidata_id, result.wikidata_values, result.deprecated] }).to eq([[500, 1, true]])
  end

  it 'reports deprecated associations even when the item has no other values' do
    game = create(:game, wikidata_id: 100)
    create(:game_platform, game: game, platform: create(:platform, wikidata_id: 500))
    stub_wikidata(100 => { 'P400' => [[500, :deprecated]] })

    expect(results.map { |result| [result.record_wikidata_id, result.wikidata_values, result.deprecated] }).to eq([[500, 0, true]])
  end

  it 'does not report a value that also has a non-deprecated statement' do
    game = create(:game, wikidata_id: 100)
    create(:game_platform, game: game, platform: create(:platform, wikidata_id: 500))
    stub_wikidata(100 => { 'P400' => [[500, :deprecated], 500] })

    expect(results).to be_empty
  end

  it 'does not mark associations missing from Wikidata as deprecated' do
    game = create(:game, wikidata_id: 100)
    create(:game_platform, game: game, platform: create(:platform, wikidata_id: 500))
    stub_wikidata(100 => { 'P400' => [[501, :deprecated], 502] })

    expect(results.map(&:deprecated)).to eq([false])
  end

  it 'queries Wikidata in chunks' do
    stub_const("#{described_class}::CHUNK_SIZE", 2)
    3.times { |i| create(:game, wikidata_id: 100 + i) }
    stub_wikidata({})

    results
    expect(WikidataSparql).to have_received(:query).twice
  end

  describe '#remove' do
    it 'destroys the join row and updates the counter cache' do
      game = create(:game, wikidata_id: 100)
      platform = create(:platform, wikidata_id: 500)
      kept = create(:platform, wikidata_id: 501)
      create(:game_platform, game: game, platform: platform)
      create(:game_platform, game: game, platform: kept)
      stub_wikidata(100 => { 'P400' => [[500, :deprecated], 501] })

      check = described_class.new
      check.each_result { |result| expect(check.remove(result)).to be(true) }

      expect(game.platforms.pluck(:id)).to eq([kept.id])
      expect(platform.reload.games_count).to eq(0)
    end

    it 'recounts companies' do
      game = create(:game, wikidata_id: 100)
      company = create(:company, wikidata_id: 603)
      create(:game_developer, game: game, company: company)
      stub_wikidata(100 => { 'P178' => [[603, :deprecated]] })

      check = described_class.new
      check.each_result { |result| check.remove(result) }

      expect(game.developers).to be_empty
      expect(company.reload.games_count).to eq(0)
    end

    it 'clears the series' do
      series = create(:series, wikidata_id: 600)
      game = create(:game, wikidata_id: 100, series: series)
      stub_wikidata(100 => { 'P179' => [[600, :deprecated]] })

      check = described_class.new
      check.each_result { |result| check.remove(result) }

      expect(game.reload.series_id).to be_nil
    end

    it 'clears the series of a game that fails validation, with a version and counter cache update', versioning: true do
      series = create(:series, wikidata_id: 600)
      game = create(:game, wikidata_id: 100, series: series)
      game.update_column(:name, 'a' * 121) # rubocop:disable Rails/SkipsModelValidations
      stub_wikidata(100 => { 'P179' => [[600, :deprecated]] })

      check = described_class.new
      expect { check.each_result { |result| check.remove(result) } }
        .to change { game.versions.count }.by(1)

      expect(game.reload.series_id).to be_nil
      expect(series.reload.games_count).to eq(0)
    end

    it 'returns false when the association is already gone' do
      game = create(:game, wikidata_id: 100)
      create(:game_platform, game: game, platform: create(:platform, wikidata_id: 500))
      stub_wikidata(100 => { 'P400' => [[500, :deprecated]] })

      check = described_class.new
      found = []
      check.each_result { |result| found << result }
      GamePlatform.delete_all

      expect(check.remove(found.first)).to be(false)
    end
  end

  it 'never writes to the games' do
    game = create(:game, wikidata_id: 100)
    create(:game_platform, game: game, platform: create(:platform, wikidata_id: 500))
    stub_wikidata(100 => { 'P400' => [501] })

    expect { results }.not_to(change { [game.reload.attributes, game.platforms.pluck(:id)] })
  end
end
