# frozen_string_literal: true

namespace :vglist do
  namespace :unmatched_games do
    desc "Clean out the unmatched_games table."
    task clean: :environment do
      puts 'Cleaning out UnmatchedGames...'

      before_count = UnmatchedGame.count

      # external_service_id is text, while the Steam app ID columns are
      # integers, so the subqueries cast them to text for the comparison. Each
      # cleanup is a single DELETE: UnmatchedGame has no callbacks or dependent
      # records, so there's no need to load and destroy the rows one at a time.
      steam_unmatched_games = UnmatchedGame.where(external_service_name: 'Steam')

      # Delete all the UnmatchedGame records where the game is already on the
      # Steam Blocklist.
      blocklisted_count = steam_unmatched_games.where(
        external_service_id: SteamBlocklist.select('steam_app_id::text')
      ).delete_all

      # Delete all the UnmatchedGame records where the game is already
      # represented by a SteamAppId for a game.
      matched_count = steam_unmatched_games.where(
        external_service_id: SteamAppId.select('app_id::text')
      ).delete_all

      puts "Removed #{matched_count} records for games now in the database and #{blocklisted_count} for blocklisted Steam apps."
      puts "Unmatched Games cleaned. #{before_count - UnmatchedGame.count} records removed. #{UnmatchedGame.count} records remaining."
    end
  end
end
