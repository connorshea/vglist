# frozen_string_literal: true

namespace :import do
  require 'ruby-progressbar'

  # Replaces game covers that are square or wider than they are tall with the
  # game's IGDB cover, where IGDB's is a proper portrait one. Only games with
  # an IGDB ID and a cover are checked. See IgdbCoverReplacement for each
  # outcome.
  #
  # Set DRY_RUN=1 to see what would be replaced without replacing anything.
  # (Covers whose size was never recorded are still analyzed, which saves
  # their width and height but doesn't change the cover.) The report is CSV on
  # stdout, so it can be redirected to a file; progress and the summary go to
  # stderr. Optional env vars:
  #
  #   MIN_ID/MAX_ID  limit the run to a range of game IDs
  #   MIN_RATIO      how many times taller than wide IGDB's cover must be
  #                  (default 1.2)
  #   BATCH_SIZE     games per IGDB query (default and maximum 500)
  #
  # Games are checked in ID order, a batch at a time, and each batch is
  # replaced and written out before the next is fetched. After every batch,
  # stderr says which MIN_ID resumes from the next one.
  #
  #   DRY_RUN=1 setsid nohup bundle exec rake import:igdb:replace_wide_covers \
  #     > wide-covers.csv 2> wide-covers.log < /dev/null &
  desc "Replace square or wide game covers with the game's IGDB cover when that one is portrait. DRY_RUN=1 to preview."
  task 'igdb:replace_wide_covers': :environment do
    dry_run = ENV['DRY_RUN'].present?

    # Float() rather than to_f, so a typo stops the run instead of becoming 0.0.
    min_ratio = ENV['MIN_RATIO'].present? ? Float(ENV['MIN_RATIO'], exception: false) : IgdbCoverReplacement::MIN_RATIO
    abort "MIN_RATIO must be a number more than 1, got #{ENV['MIN_RATIO'].inspect}." unless min_ratio.is_a?(Float) && min_ratio > 1

    games = Game.all
    games = games.where(id: ENV['MIN_ID'].to_i..) if ENV['MIN_ID'].present?
    games = games.where(id: ..ENV['MAX_ID'].to_i) if ENV['MAX_ID'].present?

    replacement = IgdbCoverReplacement.new(
      games: games,
      dry_run: dry_run,
      min_ratio: min_ratio,
      batch_size: ENV.fetch('BATCH_SIZE', IgdbCoverReplacement::BATCH_SIZE).to_i
    )

    # Set whodunnit to 'system' for any audited changes made by this Rake task.
    PaperTrail.request.whodunnit = 'system'
    # Limit logging in production to allow the progress bar to work.
    Rails.logger.level = 2 if Rails.env.production?

    total = replacement.count
    progress_bar = ProgressBar.create(
      total: total,
      output: $stderr,
      format: "\e[0;32m%c/%C |%b>%i| %e\e[0m"
    )

    csv_value = lambda do |value|
      string = value.to_s
      string.match?(/[",\r\n]/) ? "\"#{string.gsub('"', '""')}\"" : string
    end

    report_columns = IgdbCoverReplacement::REPORT_COLUMNS
    $stdout.puts report_columns.join(',')
    $stdout.flush

    counts = Hash.new(0)
    replacement.each_batch do |results, last_game_id, size|
      results.each do |result|
        counts[result.action] += 1
        $stdout.puts report_columns.map { |column| csv_value.call(result[column]) }.join(',')
      end
      $stdout.flush

      progress_bar.progress += size
      progress_bar.log "Done through game ID #{last_game_id}. To resume from here, rerun with MIN_ID=#{last_game_id + 1}."
    end
    progress_bar.finish unless progress_bar.finished?

    wide = counts.values.sum - counts[:unreadable]
    warn "Checked #{total} games with an IGDB ID and a cover; #{wide} covers are square or wide."
    if dry_run
      warn "DRY RUN, nothing was changed. Would have replaced #{counts[:replace]} covers with IGDB's."
    else
      warn "Replaced #{counts[:replaced]} covers with IGDB's; #{counts[:skipped]} skipped because the game changed, #{counts[:error]} failed."
    end
    warn "#{counts[:igdb_not_portrait]} IGDB covers aren't portrait, #{counts[:no_igdb_cover]} games have no IGDB cover, " \
         "and #{counts[:igdb_size_unknown]} IGDB covers have no size."
    warn "#{counts[:unreadable]} vglist covers couldn't be analyzed." if counts[:unreadable].positive?
  end
end
