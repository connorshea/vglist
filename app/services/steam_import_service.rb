# frozen_string_literal: true

require 'net/http'

class SteamImportService
  attr_reader :user

  attr_accessor :steam_account

  def initialize(user:, update_hours: false)
    @user = user
    @steam_account = @user.external_account
    @update_hours = update_hours
  end

  class Error < StandardError; end

  class NoGamesError < Error; end

  # Another import for the same user hasn't finished yet.
  class AlreadyRunningError < Error; end

  # The first key of the Postgres advisory lock that stops two imports for the
  # same user from running at once (the second key is the user's ID).
  LOCK_KEY = 5_173

  def call
    raise Error, 'No Steam account.' if steam_account.nil?

    # A big first import can take a minute or more, long enough for a client
    # to give up and retry. Without the lock, each retry would tie up another
    # Puma thread repeating the same work, and fail on the unique index when
    # both try to add the same game.
    with_import_lock { import }
  end

  private

  def import
    uri = URI(steam_api_url)
    begin
      # The import runs synchronously inside a GraphQL request, so don't let a
      # slow Steam API tie up the Puma thread for Net::HTTP's 60s defaults.
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 20) do |http|
        http.request(Net::HTTP::Get.new(uri))
      end
    rescue Net::OpenTimeout, Net::ReadTimeout
      raise Error, 'Steam API Request timed out.'
    end

    raise Error, 'Steam API Request failed.' unless response.is_a?(Net::HTTPSuccess)

    json = JSON.parse(response.body)
    games = json.dig('response', 'games')

    raise NoGamesError if games.nil?

    blocklisted_steam_app_ids = SteamBlocklist.pluck(:steam_app_id).to_set

    # Filter out games with no icon, as they tend to be random server software and such.
    games.reject! { |game| game['img_icon_url'].blank? }

    # The Steam IDs for all games that were just imported from Steam.
    steam_ids = games.map { |g| g['appid'].to_i }.uniq

    # An array of ID pairs for the Steam App ID and vglist game ID, lists all
    # the games that were sent from the Steam API that could be found in our
    # database.
    matching_app_and_game_ids = SteamAppId.where(app_id: steam_ids).pluck(:app_id, :game_id)
    # A hash that stores all the Steam App IDs and Game IDs.
    matching_app_and_game_ids_hash = matching_app_and_game_ids.each_with_object({}) do |(app_id, game_id), hash|
      hash[app_id] = game_id
    end
    # Get a list of Steam IDs that weren't found in the vglist database.
    missing_ids = steam_ids.to_set - matching_app_and_game_ids.map(&:first).to_set
    # Index the games by their Steam App ID so the unmatched games (and the
    # playtime of each matched app) can be looked
    # up in constant time rather than by scanning the whole array for each one.
    # The first game wins for any duplicated app ID, matching `Array#find`.
    games_by_app_id = games.each_with_object({}) do |game, hash|
      hash[game['appid']] = game unless hash.key?(game['appid'])
    end

    create_time = Time.current

    # A vglist game can have more than one Steam App ID (e.g. a re-release
    # under a new app), and a user can own several of them. Sum the playtime
    # per vglist game so each game gets one hours played value. Otherwise
    # every app would overwrite the previous one's hours, and the game would
    # be reported as updated on every import even though nothing changed.
    minutes_by_game_id = Hash.new(0)
    games_by_app_id.each_value do |game_info|
      next if missing_ids.include?(game_info['appid'])

      minutes_by_game_id[matching_app_and_game_ids_hash[game_info['appid']]] += game_info['playtime_forever'].to_i
    end

    game_structs = minutes_by_game_id.map do |game_id, minutes|
      GameStruct.new(
        hours_played: (minutes.to_f / 60).round(1),
        game_id: game_id,
        user_id: user.id,
        created_at: create_time,
        updated_at: create_time
      )
    end

    created = []
    updated = []
    # Each updated entry's hours played from before the import, by entry ID.
    previous_hours = {}
    if game_structs.any?
      game_structs.each do |game_struct|
        game_purchase = GamePurchase.find_by(game_id: game_struct.game_id, user_id: game_struct.user_id)
        if game_purchase.nil?
          created << GamePurchase.create(**game_struct.to_h)
        # If we're intending to update the hours played value, update it!
        elsif @update_hours
          # Skip if there's no change in the hours played.
          next if game_struct.hours_played == game_purchase[:hours_played]

          # Skip validations: an unrelated invalid field (e.g. a start date
          # after the completion date, saved before that rule existed) would
          # otherwise make the save fail silently, and the game would be
          # reported as updated on every import without its hours changing.
          previous_hours[game_purchase.id] = game_purchase.hours_played
          game_purchase.update_attribute(:hours_played, game_struct.hours_played) # rubocop:disable Rails/SkipsModelValidations
          updated << game_purchase.reload
        end
      end
    end
    created_purchases = GamePurchase.where(id: created.pluck('id'))
    updated_purchases = GamePurchase.where(id: updated.pluck('id'))

    unmatched = missing_ids.to_a.filter_map do |id|
      game = games_by_app_id[id]

      next unless game

      # Exclude any games with Steam IDs that are blocklisted.
      next if blocklisted_steam_app_ids.include?(game['appid'].to_i)

      Unmatched.new(name: game['name'], steam_id: game['appid'])
    end

    # Log any unmatched games that we tried to import, for later.
    SteamImportLoggingService.new(user: user, unmatched_from_import: unmatched).call

    Result.new(
      created: created_purchases,
      updated: updated_purchases,
      unmatched: unmatched,
      previous_hours: previous_hours
    )
  end

  GameStruct = Struct.new(:hours_played, :game_id, :user_id, :created_at, :updated_at)

  Unmatched = Struct.new(:name, :steam_id)

  # previous_hours maps each updated entry's ID to its hours played from
  # before the import (nil if it had none).
  Result = Struct.new(:created, :updated, :unmatched, :previous_hours) do
    # Returns the games for all the newly created game purchases.
    def added_games
      Game.joins(:game_purchases).merge(created)
    end

    # Returns the games for all the updated game purchases.
    def updated_games
      Game.joins(:game_purchases).merge(updated)
    end
  end

  def steam_api_url
    "https://api.steampowered.com/IPlayerService/GetOwnedGames/v1/?key=#{ENV['STEAM_WEB_API_KEY']}&steamid=#{steam_account_id}&include_appinfo=1&include_played_free_games=1"
  end

  def steam_account_id
    steam_account[:steam_id]
  end

  # Runs the block while holding a session-level advisory lock for this user,
  # or raises AlreadyRunningError when another import holds it. The lock is
  # released as soon as the block finishes, and Postgres drops it if the
  # connection dies.
  #
  # The lock queries bypass the query cache: Rails caches SELECTs for the
  # whole request (or test), so a second import on the same connection with
  # no writes in between would get the first unlock's cached result and
  # never actually release the lock.
  def with_import_lock
    ActiveRecord::Base.connection_pool.with_connection do |connection|
      lock_args = "#{LOCK_KEY}, #{Integer(user.id)}"
      raise AlreadyRunningError unless connection.uncached { connection.select_value("SELECT pg_try_advisory_lock(#{lock_args})") }

      begin
        yield
      ensure
        connection.uncached { connection.select_value("SELECT pg_advisory_unlock(#{lock_args})") }
      end
    end
  end
end
