# frozen_string_literal: true

namespace :vglist do
  namespace :wikidata do
    require 'ruby-progressbar'

    # Reports platforms, genres, engines, developers, publishers and series on
    # games that the game's Wikidata item doesn't have, and removes the ones
    # Wikidata only has as deprecated statements. Associations that are just
    # missing from Wikidata are reported but never removed, since they may have
    # been added by hand. See WikidataAssociationCheck.
    #
    # The report is CSV on stdout, so it can be redirected to a file; progress
    # and the summary go to stderr. The `action` column says what happened to
    # each association:
    #
    #   removed       deprecated on Wikidata and removed
    #   would_remove  deprecated on Wikidata, not removed because of DRY_RUN
    #   limit         deprecated on Wikidata, not removed because MAX_REMOVALS
    #                 was reached
    #   kept          missing from Wikidata but not deprecated; review by hand
    #   already_gone  deprecated on Wikidata, but removed since it was read
    #
    # Optional env vars:
    #
    #   DRY_RUN        report only, remove nothing
    #   MAX_REMOVALS   stop removing after this many (default 500); the rest
    #                  are reported as `limit`. Removed ones are gone on the
    #                  next run, so running again picks up where this stopped.
    #   ASSOCIATIONS   comma-separated subset to check, e.g. platforms,genres
    #                  (default: all of them)
    #   INCLUDE_EMPTY  also report associations for properties the Wikidata
    #                  item has no values for at all (noisier)
    #   MIN_ID/MAX_ID  limit the check to a range of game IDs
    #
    #   DRY_RUN=1 bundle exec rake vglist:wikidata:check_game_associations > associations.csv
    desc "Report game platforms, genres, engines, developers, publishers and series that Wikidata doesn't have, " \
         "and remove the ones Wikidata deprecates. DRY_RUN=1 to only report."
    task check_game_associations: :environment do
      games = Game.all
      games = games.where(id: ENV['MIN_ID'].to_i..) if ENV['MIN_ID'].present?
      games = games.where(id: ..ENV['MAX_ID'].to_i) if ENV['MAX_ID'].present?

      associations = ENV['ASSOCIATIONS'].presence&.split(',')&.map { |name| name.strip.to_sym } ||
                     WikidataAssociationCheck::ASSOCIATIONS.keys

      dry_run = ENV['DRY_RUN'].present?
      max_removals = Integer(ENV.fetch('MAX_REMOVALS', 500))

      check = WikidataAssociationCheck.new(
        games: games,
        associations: associations,
        include_empty: ENV['INCLUDE_EMPTY'].present?
      )

      # Set whodunnit to 'system' for any audited changes made by this Rake task.
      PaperTrail.request.whodunnit = 'system'

      # Limit logging in production to allow the progress bar to work.
      Rails.logger.level = 2 if Rails.env.production?

      progress_bar = ProgressBar.create(
        total: check.count,
        output: $stderr,
        format: "\e[0;32m%c/%C |%b>%i| %e\e[0m"
      )

      csv_value = lambda do |value|
        string = value.to_s
        string.match?(/[",\r\n]/) ? "\"#{string.gsub('"', '""')}\"" : string
      end

      counts = Hash.new(0)
      removed = 0
      actions = Hash.new(0)
      columns = %i[association game_id game_name game_wikidata_id record_id record_name record_wikidata_id wikidata_values deprecated]

      $stdout.puts [*columns, :action].join(',')
      check.each_result(on_chunk: ->(size) { progress_bar.progress += size }) do |result|
        counts[result.association] += 1

        action =
          if !result.deprecated
            :kept
          elsif dry_run
            :would_remove
          elsif removed >= max_removals
            :limit
          elsif check.remove(result)
            removed += 1
            :removed
          else
            # Removed by someone else since the batch was read.
            :already_gone
          end
        actions[action] += 1

        $stdout.puts [*columns.map { |column| csv_value.call(result[column]) }, action].join(',')
      end
      progress_bar.finish unless progress_bar.finished?

      warn "Checked #{check.count} games with Wikidata IDs."
      associations.each do |association|
        warn "#{counts[association]} #{association} not on Wikidata."
      end
      warn "Deprecated on Wikidata: #{actions[:removed]} removed, #{actions[:would_remove]} would be removed (DRY_RUN), " \
           "#{actions[:limit]} left because MAX_REMOVALS (#{max_removals}) was reached."
      warn "Run again to remove the rest." if actions[:limit].positive?
    end
  end
end
