# frozen_string_literal: true

# Finds games whose cover is square or wider than it is tall (usually a
# screenshot, banner or logo rather than box art) and, where IGDB has a proper
# portrait cover for the game, replaces vglist's cover with IGDB's.
#
# Only games with both an IGDB ID and a cover are checked. A cover's size
# comes from its blob's metadata; a blob that was never analyzed is analyzed
# first, which downloads it once and (except in a dry run) saves its width
# and height.
#
# Games are worked through in ID order, a batch at a time, with one IGDB query
# per batch for the games in it that have a wide or square cover. For each of
# those games, #each_batch yields one result:
#
#   * :replace           -> IGDB's cover is portrait; with `dry_run: false`
#                           it's swapped in and becomes :replaced.
#   * :replaced          -> the cover was swapped for IGDB's.
#   * :igdb_not_portrait -> IGDB's cover isn't tall enough either. Nothing is
#                           changed.
#   * :no_igdb_cover     -> IGDB has no (non-animated) cover for the game, or
#                           doesn't know its slug.
#   * :igdb_size_unknown -> IGDB didn't say how big its cover is.
#   * :unreadable        -> vglist's cover couldn't be analyzed, so its shape
#                           is unknown.
#   * :skipped           -> the game, its IGDB ID or its cover changed since
#                           the batch was checked.
#   * :error             -> downloading or attaching IGDB's cover failed.
#
# Games whose cover is already portrait produce no result.
class IgdbCoverReplacement
  # Games per batch, and so per IGDB query (IGDB returns at most 500 results).
  BATCH_SIZE = IgdbClient::MAX_LIMIT

  # How much taller than wide IGDB's cover has to be. Box art is usually 3:4
  # (1.33) or taller; this leaves room for slightly squarer scans while still
  # turning down covers that are only just taller than they are wide.
  MIN_RATIO = 1.2

  # IGDB allows 4 image downloads a second, like its API.
  DOWNLOAD_INTERVAL = 0.25

  Result = Struct.new(
    :action,
    :game_id,
    :game_name,
    :igdb_id,
    :old_width,
    :old_height,
    :igdb_width,
    :igdb_height,
    :igdb_cover_url,
    :error,
    # Not reported; used to check the cover hasn't changed before replacing it.
    :old_blob_id,
    keyword_init: true
  )

  # The result columns that go in a report.
  REPORT_COLUMNS = (Result.members - [:old_blob_id]).freeze

  # @param games [ActiveRecord::Relation] the games to check; those without an
  #   IGDB ID or a cover are left out.
  # @param client [IgdbClient]
  # @param dry_run [Boolean] report what would be replaced without replacing it
  # @param min_ratio [Float] how many times taller than wide IGDB's cover must be
  # @param batch_size [Integer] games per batch, at most BATCH_SIZE
  def initialize(games: Game.all, client: IgdbClient.new, dry_run: false, min_ratio: MIN_RATIO, batch_size: BATCH_SIZE)
    # A ratio of 1 or less would accept square or wide IGDB covers, so a typo
    # (MIN_RATIO=abc is 0.0) would swap every wide cover for another wide one.
    raise ArgumentError, "min_ratio must be more than 1, got #{min_ratio.inspect}" unless min_ratio.is_a?(Numeric) && min_ratio.finite? && min_ratio > 1

    @games = games.joins(:cover_attachment).where.not(igdb_id: [nil, ''])
    @client = client
    @dry_run = dry_run
    @min_ratio = min_ratio
    @batch_size = batch_size.clamp(1, BATCH_SIZE)
    @next_download_at = 0.0
  end

  # The number of games that will be checked.
  delegate :count, to: :@games

  # Check (and, unless it's a dry run, replace) the games a batch at a time,
  # in ID order, so the caller can report each batch as it's done and resume
  # from the game after `last_game_id` if the run is interrupted.
  #
  # @yieldparam results [Array<Result>]
  # @yieldparam last_game_id [Integer] the highest game ID in the batch
  # @yieldparam size [Integer] how many games the batch had
  # @return [void]
  def each_batch
    @games.in_batches(of: @batch_size) do |batch|
      # Only what's needed to decide; a game is loaded in full when its cover
      # is replaced.
      games = batch.select(:id, :name, :igdb_id).includes(cover_attachment: :blob).order(:id).to_a
      results = plan_batch(games)
      results.each { |result| replace!(result) } unless @dry_run
      yield results, games.last.id, games.size
    end
  end

  # Swap a game's cover for IGDB's. Any action other than :replace is left
  # alone. If the game's IGDB ID or cover changed since it was checked, the
  # action becomes :skipped. That's checked before downloading, to save the
  # download, and again with the game locked while the new cover is attached.
  #
  # @param result [Result]
  # @return [Result] the same result, updated
  def replace!(result)
    return result unless result.action == :replace

    unless unchanged?(Game.find_by(id: result.game_id), result)
      result.action = :skipped
      return result
    end

    wait_for_download_turn
    image = IgdbCoverFetcher.fetch(result.igdb_cover_url)
    # Report the URL that was actually downloaded, which is the 1080p one
    # when the original was too big.
    result.igdb_cover_url = image.uri.to_s
    begin
      attach_cover(image, result)
    ensure
      image.close
    end
    result
  # Any failure (a download, R2 upload or database error) is reported for
  # this game rather than ending the run, which would also lose the rest of
  # the batch's report rows.
  rescue StandardError => e
    if result.action == :replaced
      result.error = "Cover replaced, but then: #{e.message}"
    else
      result.action = :error
      result.error = e.message
    end
    result
  end

  private

  # Decide what to do for each game in a batch whose cover is wide or square.
  def plan_batch(games)
    results = games.filter_map { |game| plan_game(game) }
    candidates = results.select { |result| result.action.nil? }
    return results if candidates.empty?

    covers = igdb_covers(candidates.map(&:igdb_id))
    candidates.each do |result|
      cover = covers[result.igdb_id]
      if cover.nil? || cover['url'].blank?
        result.action = :no_igdb_cover
        next
      end

      result.igdb_cover_url = full_size_url(cover['url'])
      result.igdb_width = cover['width']
      result.igdb_height = cover['height']
      result.action = if result.igdb_width.blank? || result.igdb_height.blank?
                        :igdb_size_unknown
                      elsif portrait?(result.igdb_width, result.igdb_height)
                        :replace
                      else
                        :igdb_not_portrait
                      end
    end
    results
  end

  # A result with no action yet for a game whose cover is wide or square, an
  # :unreadable result, or nil for a game whose cover is fine.
  def plan_game(game)
    blob = game.cover_attachment.blob
    result = Result.new(game_id: game.id, game_name: game.name, igdb_id: game.igdb_id, old_blob_id: blob.id)

    width, height = dimensions(blob)
    if width.nil? || height.nil?
      result.action = :unreadable
      return result
    end
    return if height > width

    result.old_width = width
    result.old_height = height
    result
  rescue *VariantBackfillService::SKIPPABLE_ERRORS => e
    result.action = :unreadable
    result.error = e.message
    result
  end

  # A blob's width and height. A blob that was never analyzed is analyzed
  # first, which saves its size. A dry run measures it without saving, since
  # saving a blob also touches its game.
  def dimensions(blob)
    metadata = blob.metadata
    unless metadata.key?('width') && metadata.key?('height')
      if @dry_run
        analyzer = ActiveStorage.analyzers.detect { |klass| klass.accept?(blob) }
        metadata = analyzer ? analyzer.new(blob).metadata.stringify_keys : {}
      else
        blob.analyze
        metadata = blob.metadata
      end
    end
    [metadata['width'], metadata['height']]
  end

  # Each slug's IGDB cover (url, width and height), from one query.
  def igdb_covers(slugs)
    quoted = slugs.map { |slug| "\"#{slug.gsub(/["\\]/) { |char| "\\#{char}" }}\"" }
    body = <<~APICALYPSE
      fields slug, cover.url, cover.width, cover.height;
      where slug = (#{quoted.join(', ')}) & cover != null & cover.animated != true;
      limit #{IgdbClient::MAX_LIMIT};
    APICALYPSE

    @client.query('games', body).each_with_object({}) do |igdb_game, covers|
      covers[igdb_game['slug']] ||= igdb_game['cover'] if igdb_game['cover'].is_a?(Hash)
    end
  end

  def portrait?(width, height)
    width.to_i.positive? && height.to_f / width >= @min_ratio
  end

  # Cover URLs from the API look like
  # "//images.igdb.com/igdb/image/upload/t_thumb/co2lc8.jpg"; add the protocol
  # and ask for the original, full-resolution size instead. IgdbCoverFetcher
  # falls back to 1080p when the original is too big to be a cover.
  def full_size_url(url)
    url = "https:#{url}" if url.start_with?('//')
    url.sub('/t_thumb/', '/t_original/')
  end

  def unchanged?(game, result)
    game.present? && game.igdb_id == result.igdb_id && game.cover.blob&.id == result.old_blob_id
  end

  def attach_cover(image, result)
    # Check the file itself, not just what IGDB said about it.
    vips_image = Vips::Image.new_from_file(image.io.path)
    width = vips_image.width
    height = vips_image.height
    unless portrait?(width, height)
      result.action = :igdb_not_portrait
      result.error = "Downloaded cover is #{width}x#{height}."
      return
    end

    # Upload before attaching. Attaching an IO uploads it only after the
    # game's transaction commits, so a failed upload (an R2 hiccup, say) would
    # leave the game pointing at a blob with no file while its old cover is
    # queued for purging. Uploading first means a failure changes nothing.
    new_blob = ActiveStorage::Blob.create_and_upload!(
      io: image.io,
      filename: "#{result.game_id}_from_igdb.#{image.extension.presence || 'jpg'}",
      # Recorded now so ActiveStorage doesn't queue an AnalyzeJob that
      # downloads the cover again to find them.
      metadata: { analyzed: true, width: width, height: height }
    )

    # Run jobs inline while the cover is swapped: replacing the attachment
    # queues a PurgeJob for the old cover (and purging it queues one for each
    # of its sizes), and a rake task's in-process job queue is dropped when it
    # exits.
    StorageCleanupService.with_inline_jobs do
      game, old_blob = lock_and_attach(new_blob, result)
      next if game.nil?

      begin
        VariantBackfillService.new(game.cover, Game::COVER_SIZES.keys).call(original: image.io)
      rescue *VariantBackfillService::SKIPPABLE_ERRORS => e
        # ReadyVariant serves the original until its sizes exist.
        result.error = "Cover replaced, but its sizes could not be created: #{e.message}"
      end

      purge_old_cover(old_blob)
    end
  ensure
    # An uploaded cover that didn't end up attached (the game changed, or the
    # attach failed) isn't needed.
    new_blob.purge if new_blob && !ActiveStorage::Attachment.exists?(blob_id: new_blob.id)
  end

  # Attach the uploaded cover with the game locked, so an edit made since the
  # game was checked (or during the download) isn't overwritten. Returns the
  # game and its old cover's blob, or nil if the cover wasn't replaced.
  def lock_and_attach(new_blob, result)
    Game.transaction do
      game = Game.lock.find_by(id: result.game_id)
      if unchanged?(game, result)
        old_blob = game.cover.blob
        # The sizes are created afterwards from the file we already have, so
        # attaching shouldn't also queue a TransformJob for each one.
        game.skip_cover_preprocessing = true
        game.cover.attach(new_blob)

        if game.errors.any? || game.reload.cover.blob&.id != new_blob.id
          result.action = :error
          result.error = game.errors.full_messages.presence&.join(', ') || 'Cover could not be attached.'
          nil
        else
          result.action = :replaced
          [game, old_blob]
        end
      else
        result.action = :skipped
        nil
      end
    end
  end

  # The PurgeJob queued when the attachment was replaced has normally removed
  # the old cover already; this makes sure of it.
  def purge_old_cover(blob)
    blob = ActiveStorage::Blob.find_by(id: blob.id)
    blob.purge if blob && !ActiveStorage::Attachment.exists?(blob_id: blob.id)
  end

  def wait_for_download_turn
    now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    delay = @next_download_at - now
    sleep(delay) if delay.positive?
    @next_download_at = [now, @next_download_at].max + DOWNLOAD_INTERVAL
  end
end
