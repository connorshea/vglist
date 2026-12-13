# frozen_string_literal: true

require 'rails_helper'

RSpec.describe IgdbCoverReplacement do
  let(:client) { instance_double(IgdbClient) }

  def jpeg(width, height)
    Vips::Image.black(width, height).write_to_buffer('.jpg')
  end

  # A game with an IGDB ID and a cover of the given size. `analyzed: false`
  # leaves the size out of the blob's metadata.
  def game_with_cover(width, height, analyzed: true, **attributes)
    game = create(:game, igdb_id: "game-#{SecureRandom.hex(4)}", **attributes)
    metadata = analyzed ? { analyzed: true, width: width, height: height } : {}
    game.cover.attach(io: StringIO.new(jpeg(width, height)), filename: 'cover.jpg', content_type: 'image/jpeg', metadata: metadata)
    game.reload
  end

  # IGDB knows a cover of the given size for each game.
  def stub_igdb(covers)
    allow(client).to receive(:query).and_return(
      covers.map do |game, (width, height)|
        { 'id' => 1, 'slug' => game.igdb_id, 'cover' => { 'url' => "//images.igdb.com/igdb/image/upload/t_thumb/#{game.igdb_id}.jpg", 'width' => width, 'height' => height } }
      end
    )
  end

  def stub_download(width, height)
    stub_request(:get, %r{images\.igdb\.com/igdb/image/upload/t_original/})
      .to_return(status: 200, body: jpeg(width, height), headers: { 'Content-Type' => 'image/jpeg' })
  end

  def results(**options)
    collected = []
    described_class.new(client: client, **options).each_batch { |batch| collected.concat(batch) }
    collected
  end

  before(:each) do
    allow(Addrinfo).to receive(:getaddrinfo).and_return([Addrinfo.ip('93.184.216.34')])
  end

  it 'replaces a wide cover with a portrait IGDB cover, with its sizes, and purges the old one', :aggregate_failures do
    game = game_with_cover(100, 50)
    old_blob = game.cover.blob
    stub_igdb(game => [300, 400])
    stub_download(30, 40)

    result = results.sole

    expect(result.to_h).to include(action: :replaced, old_width: 100, old_height: 50, igdb_width: 300, igdb_height: 400,
                                   igdb_cover_url: "https://images.igdb.com/igdb/image/upload/t_original/#{game.igdb_id}.jpg")
    cover = game.reload.cover
    expect(cover.blob).not_to eq(old_blob)
    expect(cover.filename.to_s).to eq("#{game.id}_from_igdb.jpg")
    expect(cover.metadata).to include('width' => 30, 'height' => 40)
    expect(cover.blob.variant_records.count).to eq(Game::COVER_SIZES.size)
    expect(ActiveStorage::Blob.exists?(old_blob.id)).to be(false)
  end

  it 'treats a square cover as one to replace' do
    game = game_with_cover(60, 60)
    stub_igdb(game => [300, 400])
    stub_download(30, 40)

    expect(results.sole.action).to eq(:replaced)
  end

  it 'leaves portrait covers alone without asking IGDB' do
    game_with_cover(50, 100)
    allow(client).to receive(:query)

    expect(results).to be_empty
    expect(client).not_to have_received(:query)
  end

  it 'only checks games with an IGDB ID and a cover' do
    create(:game, igdb_id: 'no-cover')
    no_igdb = game_with_cover(100, 50)
    no_igdb.update!(igdb_id: nil)
    allow(client).to receive(:query)

    expect(results).to be_empty
    expect(client).not_to have_received(:query)
  end

  it 'keeps the cover when IGDB has no cover, or one that is not tall enough', :aggregate_failures do
    no_cover = game_with_cover(100, 50)
    wide = game_with_cover(100, 50)
    squarish = game_with_cover(100, 50)
    stub_igdb(wide => [400, 300], squarish => [100, 110])

    by_game = results.index_by(&:game_id)

    expect(by_game[no_cover.id].action).to eq(:no_igdb_cover)
    expect(by_game[wide.id].action).to eq(:igdb_not_portrait)
    expect(by_game[squarish.id].action).to eq(:igdb_not_portrait)
    expect([no_cover, wide, squarish].map { |game| game.reload.cover.filename.to_s }).to all(eq('cover.jpg'))
  end

  it 'reports IGDB covers without a size' do
    game = game_with_cover(100, 50)
    stub_igdb(game => [nil, nil])

    expect(results.sole.action).to eq(:igdb_size_unknown)
  end

  it 'honours min_ratio' do
    game = game_with_cover(100, 50)
    stub_igdb(game => [100, 110])
    stub_download(100, 110)

    expect(results(min_ratio: 1.05).sole.action).to eq(:replaced)
  end

  it 'refuses a min_ratio that would accept square or wide IGDB covers', :aggregate_failures do
    [0.0, 1, 1.0, Float::NAN].each do |ratio|
      expect { described_class.new(client: client, min_ratio: ratio) }.to raise_error(ArgumentError, /min_ratio must be more than 1/)
    end
  end

  it 'changes nothing in a dry run' do
    game = game_with_cover(100, 50)
    stub_igdb(game => [300, 400])

    expect(results(dry_run: true).sole.action).to eq(:replace)
    expect(game.reload.cover.filename.to_s).to eq('cover.jpg')
    expect(a_request(:get, /images\.igdb\.com/)).not_to have_been_made
  end

  it 'measures covers whose size was never recorded, without saving anything in a dry run', :aggregate_failures do
    game = game_with_cover(100, 50, analyzed: false)
    updated_at = game.updated_at
    stub_igdb(game => [300, 400])

    result = results(dry_run: true).sole

    expect(result.to_h).to include(action: :replace, old_width: 100, old_height: 50)
    expect(game.reload.cover.metadata).not_to include('width', 'height')
    expect(game.updated_at).to eq(updated_at)
  end

  it 'saves the size of a cover that was never analyzed outside a dry run' do
    game = game_with_cover(50, 100, analyzed: false)

    expect(results).to be_empty
    expect(game.reload.cover.metadata).to include('width' => 50, 'height' => 100)
  end

  it "doesn't replace the cover when the downloaded image isn't portrait after all" do
    game = game_with_cover(100, 50)
    stub_igdb(game => [300, 400])
    stub_download(40, 30)

    result = results.sole

    expect(result.to_h).to include(action: :igdb_not_portrait, error: 'Downloaded cover is 40x30.')
    expect(game.reload.cover.filename.to_s).to eq('cover.jpg')
  end

  it 'falls back to the 1080p cover when the original is too big, and reports its URL', :aggregate_failures do
    game = game_with_cover(100, 50)
    stub_igdb(game => [300, 400])
    stub_request(:get, %r{t_original/#{game.igdb_id}})
      .to_return(status: 200, body: 'a' * Game::MAX_COVER_SIZE, headers: { 'Content-Type' => 'image/jpeg' })
    stub_request(:get, %r{t_1080p/#{game.igdb_id}})
      .to_return(status: 200, body: jpeg(30, 40), headers: { 'Content-Type' => 'image/jpeg' })

    result = results.sole

    expect(result.to_h).to include(action: :replaced, error: nil,
                                   igdb_cover_url: "https://images.igdb.com/igdb/image/upload/t_1080p/#{game.igdb_id}.jpg")
    expect(game.reload.cover.metadata).to include('width' => 30, 'height' => 40)
  end

  it 'reports a failed download and keeps going', :aggregate_failures do
    games = [game_with_cover(100, 50), game_with_cover(100, 50)]
    stub_igdb(games.index_with { [300, 400] })
    stub_request(:get, %r{t_original/#{games.first.igdb_id}}).to_return(status: 404)
    stub_request(:get, %r{t_original/#{games.second.igdb_id}})
      .to_return(status: 200, body: jpeg(30, 40), headers: { 'Content-Type' => 'image/jpeg' })

    by_game = results.index_by(&:game_id)

    expect(by_game[games.first.id].action).to eq(:error)
    expect(by_game[games.first.id].error).to include('404')
    expect(games.first.reload.cover.filename.to_s).to eq('cover.jpg')
    expect(by_game[games.second.id].action).to eq(:replaced)
  end

  it 'reports a failed upload and keeps going', :aggregate_failures do
    games = [game_with_cover(100, 50), game_with_cover(100, 50)]
    stub_igdb(games.index_with { [300, 400] })
    stub_download(30, 40)
    uploads = 0
    allow(ActiveStorage::Blob.service).to receive(:upload).and_wrap_original do |original, *args, **kwargs, &block|
      uploads += 1
      raise Errno::ECONNRESET if uploads == 1

      original.call(*args, **kwargs, &block)
    end

    by_game = results.index_by(&:game_id)

    expect(by_game[games.first.id].to_h).to include(action: :error, error: /Connection reset/)
    expect(games.first.reload.cover.filename.to_s).to eq('cover.jpg')
    expect(by_game[games.second.id].action).to eq(:replaced)
  end

  it 'skips a game whose cover changed since it was checked' do
    game = game_with_cover(100, 50)
    stub_igdb(game => [300, 400])
    replacement = described_class.new(client: client, dry_run: true)
    planned = []
    replacement.each_batch { |batch| planned.concat(batch) }
    game.cover.attach(io: StringIO.new(jpeg(100, 50)), filename: 'new.jpg', content_type: 'image/jpeg')

    expect(replacement.replace!(planned.sole).action).to eq(:skipped)
    expect(game.reload.cover.filename.to_s).to eq('new.jpg')
  end

  it "skips a game whose cover changes while IGDB's is downloading" do
    game = game_with_cover(100, 50)
    stub_igdb(game => [300, 400])
    stub_download(30, 40)
    allow(RemoteImageFetcher).to receive(:fetch).and_wrap_original do |original, url|
      game.cover.attach(io: StringIO.new(jpeg(100, 50)), filename: 'new.jpg', content_type: 'image/jpeg')
      original.call(url)
    end

    expect(results.sole.action).to eq(:skipped)
    expect(game.reload.cover.filename.to_s).to eq('new.jpg')
    # The uploaded IGDB cover is purged rather than left unattached.
    expect(ActiveStorage::Blob.where('filename LIKE ?', '%_from_igdb%')).to be_empty
  end

  it "purges the old cover's sizes along with it" do
    game = game_with_cover(100, 50)
    VariantBackfillService.new(game.cover, Game::COVER_SIZES.keys).call
    old_variant_blob_ids = game.cover.blob.variant_records.map { |record| record.image.blob.id }
    stub_igdb(game => [300, 400])
    stub_download(30, 40)

    expect(results.sole.action).to eq(:replaced)
    expect(ActiveStorage::Blob.where(id: old_variant_blob_ids)).to be_empty
  end

  it 'asks IGDB once per batch, for the wide covers only' do
    wide = Array.new(3) { game_with_cover(100, 50) }
    game_with_cover(50, 100)
    stub_igdb({})

    results(batch_size: 2, dry_run: true)

    expect(client).to have_received(:query).twice
    expect(client).to have_received(:query).with('games', a_string_including("\"#{wide.first.igdb_id}\", \"#{wide.second.igdb_id}\"")).once
    expect(client).to have_received(:query).with('games', a_string_including("where slug = (\"#{wide.third.igdb_id}\")")).once
  end

  it 'yields the last game ID and size of each batch, for resuming' do
    games = Array.new(3) { game_with_cover(50, 100) }
    batches = []

    described_class.new(client: client, batch_size: 2).each_batch { |_results, last_id, size| batches << [last_id, size] }

    expect(batches).to eq([[games.second.id, 2], [games.third.id, 1]])
  end
end
