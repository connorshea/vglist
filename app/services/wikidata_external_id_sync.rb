# frozen_string_literal: true

require 'wikidata_sparql'

# Brings the external IDs on games (MobyGames, IGDB, GOG.com, Epic Games
# Store, PCGamingWiki, Giant Bomb and Steam) in line with the game's Wikidata
# item. The `import:*` tasks only fill in IDs a game doesn't have yet, so an ID
# that was later corrected on Wikidata stays wrong in vglist forever.
#
# Games are checked a chunk at a time, one SPARQL query per chunk. For each
# game and ID, #each_chunk plans one result:
#
#   * :add         -> vglist has no value; set Wikidata's.
#   * :update      -> vglist has a different value; replace it with Wikidata's.
#   * :remove      -> (Steam) an app ID that Wikidata doesn't list, while
#                     Wikidata does list others; remove it. Only with
#                     `clear_missing: true`, otherwise it's :missing.
#   * :clear       -> Wikidata has no value at all; clear vglist's. Only with
#                     `clear_missing: true`.
#   * :missing     -> as :clear, but only reported (the default). Many IDs are
#                     added by hand in vglist, and Wikidata simply not having
#                     one yet isn't a reason to throw it away.
#   * :ambiguous   -> Wikidata has several best-rank values and vglist's isn't
#                     one of them. Nothing is changed.
#   * :conflict    -> another game already has Wikidata's value, and the
#                     column is unique. Nothing is changed; the two games are
#                     probably duplicates, or the other game's item lost the ID
#                     (a later run picks it up once that's fixed).
#   * :invalid     -> Wikidata's value fails the game's validations (e.g. a
#                     malformed ID). Nothing is changed, and a malformed Steam
#                     app ID stops the game's other Steam IDs being removed.
#   * :blocklisted -> (Steam) Wikidata's app ID is on the Steam blocklist.
#
# Values vglist already matches produce no result. #apply! turns a write
# into :skipped if the game changed since it was planned.
#
# Games whose item has no "instance of" (P31) statement are skipped entirely:
# that's what a deleted or redirected (merged) item looks like, and those are
# vglist:wikidata:clean_stale_items's job. #skipped_count says how many.
#
# Single-valued columns use Wikidata's best-rank values (preferred if there are
# any, otherwise normal). Steam app IDs are a list, so every non-deprecated
# value counts. Planning only reads; #apply! carries out a planned write.
class WikidataExternalIdSync
  # Games per SPARQL round-trip.
  CHUNK_SIZE = 1000

  # A chunk at least this big where more than half the items look gone almost
  # certainly means the query service returned a partial result.
  SUSPICIOUS_CHUNK_MIN_SIZE = 10

  # Raised when too much of a chunk looks deleted to trust the response.
  class SuspiciousResultError < StandardError; end

  # A malformed value (e.g. "0" or "abc") is kept as is rather than dropped, so
  # it's reported as :invalid instead of looking like the ID is missing.
  integer = ->(value) { value.match?(/\A\d+\z/) ? value.to_i : value }

  # Column => Wikidata property, and how to turn a Wikidata value into the
  # value vglist stores (nil to ignore it). `multiple` columns are lists.
  COLUMNS = {
    mobygames_id: { property: 'P11688', normalize: integer },
    igdb_id: { property: 'P5794' },
    # GOG.com IDs also cover movies and other catalog entries; only "game/..."
    # IDs are for games, and vglist stores them without the prefix.
    gog_id: { property: 'P2725', normalize: ->(value) { value.delete_prefix('game/') if value.start_with?('game/') } },
    epic_games_store_id: { property: 'P6278' },
    pcgamingwiki_id: { property: 'P6337' },
    # Giant Bomb Wiki IDs also cover non-game pages.
    giantbomb_id: { property: 'P14470', normalize: ->(value) { value if value.start_with?('Games/') } },
    steam_app_ids: { property: 'P1733', normalize: integer, multiple: true }
  }.freeze

  # Columns a value can only be on one game at a time.
  UNIQUE_COLUMNS = %i[mobygames_id igdb_id epic_games_store_id pcgamingwiki_id giantbomb_id steam_app_ids].freeze

  WRITE_ACTIONS = %i[add update remove clear].freeze

  INSTANCE_OF = 'P31'

  Result = Struct.new(
    :action,
    :game_id,
    :game_name,
    :wikidata_id,
    :column,
    :old_value,
    :new_value,
    :other_game_id,
    :error,
    keyword_init: true
  )

  attr_reader :skipped_count

  # @param [ActiveRecord::Relation] games the games to check; games without a
  #   Wikidata ID are left out.
  # @param [Array<Symbol>] columns which of COLUMNS to sync
  # @param [Boolean] clear_missing clear values Wikidata has none for
  # @param [Integer] chunk_size games per SPARQL query
  def initialize(games: Game.all, columns: COLUMNS.keys, clear_missing: false, chunk_size: CHUNK_SIZE)
    unknown = columns - COLUMNS.keys
    raise ArgumentError, "Unknown columns: #{unknown.join(', ')}" if unknown.any?
    raise ArgumentError, 'No columns to sync' if columns.empty?

    @games = games.where.not(wikidata_id: nil)
    @columns = columns
    @clear_missing = clear_missing
    @chunk_size = chunk_size
    @skipped_count = 0
    # Values a game earlier in the run was planned to get, per column, so a
    # second game getting the same value is a conflict rather than a
    # uniqueness error when it's applied.
    @claimed = Hash.new { |hash, column| hash[column] = {} }
  end

  # The number of games that will be checked.
  delegate :count, to: :@games

  # Check the games a chunk at a time, in ID order, so the caller can apply
  # and report each chunk before the next is fetched, and resume from the game
  # after `last_game_id` if the run is interrupted. Read-only.
  #
  # @yieldparam [Array<Result>] results
  # @yieldparam [Integer] last_game_id the highest game ID in the chunk
  # @yieldparam [Integer] size how many games the chunk had
  # @return [void]
  def each_chunk
    @games.in_batches(of: @chunk_size) do |batch|
      games = batch.order(:id).pluck(:id, :name, :wikidata_id, *single_columns)
      yield plan_chunk(games), games.last.first, games.length
    end
  end

  # Carry out a planned :add, :update, :remove or :clear. Any other action is
  # a no-op. The game is locked and re-read first: if its Wikidata ID or the
  # value changed since planning, nothing is written and the action becomes
  # :skipped. On failure, the action becomes :error.
  #
  # @param [Result] result
  # @return [Result] the same result, updated
  def apply!(result)
    return result unless WRITE_ACTIONS.include?(result.action)

    Game.transaction do
      game = Game.lock.find_by(id: result.game_id)
      if game.nil? || game.wikidata_id != result.wikidata_id ||
         (result.column != :steam_app_ids && game[result.column] != result.old_value)
        result.action = :skipped
      elsif result.column == :steam_app_ids
        apply_steam(game, result)
      else
        game.update!(result.column => result.new_value)
      end
    end

    release_claim(result)
    result
  rescue ActiveRecord::ActiveRecordError => e
    result.action = :error
    result.error = e.message
    release_claim(result)
    result
  end

  private

  def single_columns
    @columns - [:steam_app_ids]
  end

  # @param [Array<Array>] games rows of [id, name, wikidata_id, *single_columns]
  # @return [Array<Result>]
  def plan_chunk(games)
    values = fetch_values(games.pluck(2).uniq)
    live = games.select { |row| values.key?(row[2]) }
    check_suspicious!(games, live)
    @skipped_count += games.length - live.length
    return [] if live.empty?

    steam_ids = @columns.include?(:steam_app_ids) ? current_steam_ids(live.map(&:first)) : {}
    plans = live.flat_map do |id, name, wikidata_id, *current|
      base = { game_id: id, game_name: name, wikidata_id: wikidata_id }
      item_values = values[wikidata_id]

      single = single_columns.each_with_index.flat_map do |column, index|
        plan_single(base, column, current[index], item_values[column])
      end
      single + (@columns.include?(:steam_app_ids) ? plan_steam(base, steam_ids.fetch(id, []), item_values[:steam_app_ids]) : [])
    end

    hold_back_steam_removals(resolve_candidates(plans))
  end

  # Only remove a game's extra Steam app IDs once every app ID Wikidata lists
  # is on it. If one can't be added (blocklisted, invalid, or another game's),
  # removing the others could leave the game with none; report them instead.
  def hold_back_steam_removals(plans)
    unsettled = plans.select { |result| result.column == :steam_app_ids && !result.new_value.nil? && result.action != :add }
                     .to_set(&:game_id)
    plans.each { |result| result.action = :missing if result.action == :remove && unsettled.include?(result.game_id) }
  end

  # Results for one single-valued column. A value to set comes back as a
  # :candidate, checked for validity and conflicts by #resolve_candidates.
  def plan_single(base, column, current, values)
    best = best_values(values)
    return [] if best.include?(current)
    return missing(base, column, current) if best.empty?

    return [Result.new(**base, action: :ambiguous, column: column, old_value: current, new_value: best.join(' | '))] if best.length > 1

    [Result.new(**base, action: :candidate, column: column, old_value: current, new_value: best.first)]
  end

  # App IDs Wikidata doesn't list are only removed with `clear_missing`, the
  # same as single-valued IDs: they may have been added by hand in vglist, and
  # Wikidata not listing them yet isn't a reason to throw them away.
  def plan_steam(base, current, values)
    wanted = values ? values.values.flatten.uniq : []
    return current.flat_map { |app_id| missing(base, :steam_app_ids, app_id) } if wanted.empty?

    adds = (wanted - current).map { |app_id| Result.new(**base, action: :candidate, column: :steam_app_ids, new_value: app_id) }
    # Wikidata's list only replaces vglist's when every value on it is usable;
    # a malformed one (reported as :invalid) might stand for one of ours.
    return adds unless wanted.all? { |app_id| app_id.is_a?(Integer) && app_id.positive? }

    extra_action = @clear_missing ? :remove : :missing
    adds + (current - wanted).map { |app_id| Result.new(**base, action: extra_action, column: :steam_app_ids, old_value: app_id) }
  end

  def missing(base, column, current)
    return [] if current.nil?

    action = @clear_missing ? :clear : :missing
    [Result.new(**base, action: action, column: column, old_value: current)]
  end

  # Preferred-rank values if there are any, otherwise normal-rank ones.
  #
  # @param [Hash{Symbol => Array}, nil] values rank => values
  def best_values(values)
    return [] if values.nil?

    (values[:preferred].presence || values[:normal] || []).uniq
  end

  # Turn :candidate results into :add/:update, or :invalid, :conflict or
  # :blocklisted.
  def resolve_candidates(plans)
    candidates = plans.select { |result| result.action == :candidate }
    return plans if candidates.empty?

    holders = current_holders(candidates)
    blocklisted = SteamBlocklist.where(
      steam_app_id: candidates.select { |result| result.column == :steam_app_ids }.map(&:new_value)
    ).pluck(:steam_app_id).to_set

    candidates.each do |result|
      if result.column == :steam_app_ids && blocklisted.include?(result.new_value)
        result.action = :blocklisted
      elsif (error = validation_error(result.column, result.new_value))
        result.action = :invalid
        result.error = error
      elsif UNIQUE_COLUMNS.include?(result.column) &&
            (other = other_holder(holders, @claimed[result.column], result))
        result.action = :conflict
        result.other_game_id = other
      else
        result.action = result.old_value.nil? ? :add : :update
        @claimed[result.column][result.new_value] = result.game_id if UNIQUE_COLUMNS.include?(result.column)
      end
    end

    plans
  end

  def other_holder(holders, claimed, result)
    [holders.dig(result.column, result.new_value), claimed[result.new_value]].compact.find do |game_id|
      game_id != result.game_id
    end
  end

  # Which games already have each candidate value, for the unique columns.
  #
  # @return [Hash{Symbol => Hash{Object => Integer}}] column => value => game ID
  def current_holders(candidates)
    candidates.select { |result| UNIQUE_COLUMNS.include?(result.column) }
              .group_by(&:column)
              .to_h do |column, results|
      values = results.map(&:new_value)
      holders =
        if column == :steam_app_ids
          SteamAppId.where(app_id: values).pluck(:app_id, :game_id).to_h
        else
          Game.where(column => values).pluck(column, :id).to_h
        end
      [column, holders]
    end
  end

  # The value's first validation error, ignoring uniqueness (checked in bulk
  # by #current_holders), or nil if it's valid.
  def validation_error(column, value)
    model, attribute = column == :steam_app_ids ? [SteamAppId, :app_id] : [Game, column]
    record = model.new(attribute => value)
    model.validators_on(attribute).each do |validator|
      validator.validate(record) unless validator.is_a?(ActiveRecord::Validations::UniquenessValidator)
    end
    record.errors.full_messages_for(attribute).first
  end

  # @return [Hash{Integer => Array<Integer>}] game ID => Steam app IDs
  def current_steam_ids(game_ids)
    SteamAppId.where(game_id: game_ids).order(:app_id).pluck(:game_id, :app_id)
              .group_by(&:first).transform_values { |rows| rows.map(&:last) }
  end

  def check_suspicious!(games, live)
    gone = games.length - live.length
    return unless games.length >= SUSPICIOUS_CHUNK_MIN_SIZE && gone * 2 > games.length

    raise SuspiciousResultError,
          "#{gone} of #{games.length} Wikidata items in one chunk have no \"instance of\" statement " \
          "(games #{games.first.first}..#{games.last.first}). The query service probably returned a " \
          "partial result; refusing to trust it."
  end

  # Every non-deprecated value of the synced properties, by rank, for the
  # items that still have an "instance of" statement. Items missing from the
  # hash are deleted, redirected, or otherwise not usable.
  #
  # @param [Array<Integer>] wikidata_ids
  # @return [Hash{Integer => Hash{Symbol => Hash{Symbol => Array}}}]
  #   item => column => rank (:preferred/:normal) => normalized values
  def fetch_values(wikidata_ids)
    column_by_property = @columns.index_by { |column| COLUMNS.fetch(column)[:property] }
    values = {}
    live = Set.new

    WikidataSparql.query(values_query(wikidata_ids, column_by_property.keys)).each do |row|
      item = row[:item].to_s[%r{\Ahttp://www\.wikidata\.org/entity/Q(\d+)\z}, 1]&.to_i
      next if item.nil?

      # Only items with an "instance of" row are live. A row for an external
      # ID alone doesn't make an item count.
      live << item if row[:property].to_s == INSTANCE_OF
      column = column_by_property[row[:property].to_s]
      next if column.nil?

      item_values = values[item] ||= {}

      normalize = COLUMNS.fetch(column)[:normalize]
      value = row[:value].to_s
      value = normalize.call(value) if normalize
      next if value.nil?

      rank = row[:rank].to_s.end_with?('PreferredRank') ? :preferred : :normal
      ((item_values[column] ||= {})[rank] ||= []) << value
    end

    live.to_a.index_with { |item| values.fetch(item, {}) }
  end

  # One row per item and "instance of" value (to tell live items from deleted
  # or redirected ones), plus one per non-deprecated external ID statement.
  # Statement nodes (p:/ps:) rather than wdt: so the rank comes back.
  def values_query(wikidata_ids, properties)
    branches = properties.map do |property|
      <<~BRANCH.strip
        { ?item p:#{property} ?statement. ?statement ps:#{property} ?value; wikibase:rank ?rank.
            FILTER(?rank != wikibase:DeprecatedRank) BIND("#{property}" AS ?property) }
      BRANCH
    end

    <<~SPARQL
      SELECT DISTINCT ?item ?property ?value ?rank WHERE {
        VALUES ?item { #{wikidata_ids.map { |id| "wd:Q#{id}" }.join(' ')} }
        { ?item wdt:#{INSTANCE_OF} ?type. BIND("#{INSTANCE_OF}" AS ?property) }
        UNION #{branches.join("\n  UNION ")}
      }
    SPARQL
  end

  # Adds or removes one Steam app ID. Already added or already removed (e.g.
  # by an editor since planning) is :skipped rather than an error.
  def apply_steam(game, result)
    if result.action == :add
      return result.action = :skipped if game.steam_app_ids.exists?(app_id: result.new_value)

      game.steam_app_ids.create!(app_id: result.new_value)
    else
      app_id = game.steam_app_ids.find_by(app_id: result.old_value)
      return result.action = :skipped if app_id.nil?

      app_id.destroy!
    end
  end

  # A value planned for a game that didn't end up with it is free again for
  # later chunks, which then check the database instead.
  def release_claim(result)
    return if %i[add update].include?(result.action)

    claimed = @claimed[result.column]
    claimed.delete(result.new_value) if claimed[result.new_value] == result.game_id
  end
end
