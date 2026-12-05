# frozen_string_literal: true

namespace :vglist do
  namespace :wikidata do
    require 'ruby-progressbar'

    # Updates the external IDs on games (MobyGames, IGDB, GOG.com, Epic Games
    # Store, PCGamingWiki, Giant Bomb and Steam) to match each game's Wikidata
    # item. See WikidataExternalIdSync for what happens in each case. Games
    # whose item was deleted or redirected are skipped; that's what
    # vglist:wikidata:clean_stale_items is for.
    #
    # Set DRY_RUN=1 to see what would change without changing anything. The
    # report is CSV on stdout, so it can be redirected to a file; progress and
    # the summary go to stderr. Optional env vars:
    #
    #   COLUMNS        comma-separated subset to sync, e.g. igdb_id,gog_id
    #                  (default: all of them)
    #   CLEAR_MISSING  also clear IDs that Wikidata has no value for, and remove
    #                  Steam app IDs it doesn't list (by default they're only
    #                  reported, as `missing`)
    #   MIN_ID/MAX_ID  limit the run to a range of game IDs
    #   CHUNK_SIZE     games per Wikidata query (default 1000)
    #
    # Games are checked in ID order, a chunk per query, and each chunk is
    # applied and written out before the next is fetched. After every chunk,
    # stderr says which MIN_ID resumes from the next one.
    #
    # A value another game already has is reported as a `conflict` and left
    # alone. If that other game's value changes during the same run, running
    # the task again picks it up.
    #
    #   DRY_RUN=1 setsid nohup bundle exec rake vglist:wikidata:sync_external_ids \
    #     > external-ids.csv 2> external-ids.log < /dev/null &
    desc "Update games' external IDs (MobyGames, IGDB, GOG, Epic, PCGamingWiki, Giant Bomb, Steam) to match Wikidata. DRY_RUN=1 to preview."
    task sync_external_ids: :environment do
      dry_run = ENV['DRY_RUN'].present?

      games = Game.all
      games = games.where(id: ENV['MIN_ID'].to_i..) if ENV['MIN_ID'].present?
      games = games.where(id: ..ENV['MAX_ID'].to_i) if ENV['MAX_ID'].present?

      columns = ENV['COLUMNS'].presence&.split(',')&.map { |name| name.strip.to_sym } ||
                WikidataExternalIdSync::COLUMNS.keys

      sync = WikidataExternalIdSync.new(
        games: games,
        columns: columns,
        clear_missing: ENV['CLEAR_MISSING'].present?,
        chunk_size: ENV.fetch('CHUNK_SIZE', WikidataExternalIdSync::CHUNK_SIZE).to_i
      )

      # Set whodunnit to 'system' for any audited changes made by this Rake task.
      PaperTrail.request.whodunnit = 'system'
      # Limit logging in production to allow the progress bar to work.
      Rails.logger.level = 2 if Rails.env.production?

      total = sync.count
      progress_bar = ProgressBar.create(
        total: total,
        output: $stderr,
        format: "\e[0;32m%c/%C |%b>%i| %e\e[0m"
      )

      csv_value = lambda do |value|
        string = value.to_s
        string.match?(/[",\r\n]/) ? "\"#{string.gsub('"', '""')}\"" : string
      end

      report_columns = %i[action game_id game_name wikidata_id column old_value new_value other_game_id error]
      $stdout.puts report_columns.join(',')
      $stdout.flush

      counts = Hash.new(0)
      sync.each_chunk do |results, last_game_id, size|
        results.each do |result|
          sync.apply!(result) unless dry_run
          counts[result.action] += 1
          $stdout.puts report_columns.map { |column| csv_value.call(result[column]) }.join(',')
        end
        $stdout.flush

        progress_bar.progress += size
        progress_bar.log "Done through game ID #{last_game_id}. To resume from here, rerun with MIN_ID=#{last_game_id + 1}."
      end
      progress_bar.finish unless progress_bar.finished?

      prefix = dry_run ? 'DRY RUN, nothing was changed. Would have: ' : ''
      warn "Checked #{total} games with Wikidata IDs; skipped #{sync.skipped_count} whose item is deleted or redirected."
      warn "#{prefix}#{counts[:add]} IDs added, #{counts[:update]} updated, " \
           "#{counts[:remove]} Steam app IDs removed, #{counts[:clear]} cleared."
      warn "#{counts[:missing]} IDs aren't on Wikidata (kept; set CLEAR_MISSING=1 to clear them)." if counts[:missing].positive?
      warn "#{counts[:conflict]} IDs already belong to another game."
      warn "#{counts[:ambiguous]} IDs have several values on Wikidata."
      warn "#{counts[:invalid]} Wikidata values are invalid and #{counts[:blocklisted]} Steam app IDs are blocklisted."
      warn "#{counts[:skipped]} changes skipped because the game changed since it was checked." unless dry_run
      warn "#{counts[:error]} IDs failed to update." unless dry_run
    end
  end
end
