# frozen_string_literal: true

require 'wikidata_sparql'

# Finds associations on games (platforms, genres, engines, developers,
# publishers and series) that the game's Wikidata item doesn't have. The
# `import:update:*` tasks only ever add associations from Wikidata, so one
# that was wrong and later fixed on Wikidata stays in vglist forever. This
# reports them for review, and `remove` deletes one. Checking never writes
# to the games.
#
# Associations can also be added by hand in vglist, so a reported one isn't
# necessarily wrong.
#
# By default an association is only reported when the Wikidata item has at
# least one other value for that property, i.e. Wikidata lists, say, other
# platforms but not this one. That's the clearest sign the value was removed
# or replaced. Pass `include_empty: true` to also report associations for
# properties the item has no values for at all; those are noisier, since many
# items simply haven't had the property filled in yet, and deleted or merged
# items look the same.
#
# Associations whose only Wikidata statements are deprecated are always
# reported, with `deprecated` set. Deprecated means an editor marked the
# statement as wrong (for example, a platform that belongs to a remaster), so
# these are the safest to remove. Imports from before the QLever migration
# read every claim regardless of rank, so they can still have them.
#
# Every non-deprecated statement counts, not just best-rank ones, so a value
# that was outranked by a preferred statement isn't reported.
class WikidataAssociationCheck
  # Games per SPARQL round-trip. Each game returns a row per value of six
  # properties, so this is smaller than the label or type checks.
  CHUNK_SIZE = 500

  # Association name => Wikidata property, and how to load it. Series is a
  # column on games; the rest are join tables.
  ASSOCIATIONS = {
    platforms: { property: 'P400', join: :game_platforms, record: :platform },
    genres: { property: 'P136', join: :game_genres, record: :genre },
    engines: { property: 'P408', join: :game_engines, record: :engine },
    developers: { property: 'P178', join: :game_developers, record: :company },
    publishers: { property: 'P123', join: :game_publishers, record: :company },
    series: { property: 'P179', record: :series }
  }.freeze

  # An association the game's Wikidata item doesn't have. `wikidata_values`
  # is how many non-deprecated values the item has for the property, and
  # `deprecated` is true when Wikidata has the value only as a deprecated
  # statement.
  Result = Struct.new(
    :association,
    :game_id,
    :game_name,
    :game_wikidata_id,
    :record_id,
    :record_name,
    :record_wikidata_id,
    :wikidata_values,
    :deprecated,
    keyword_init: true
  )

  # @param [ActiveRecord::Relation] games the games to check; games without a
  #   Wikidata ID are skipped.
  # @param [Array<Symbol>] associations which of ASSOCIATIONS to check
  # @param [Boolean] include_empty also report associations for properties
  #   the item has no values for
  def initialize(games: Game.all, associations: ASSOCIATIONS.keys, include_empty: false)
    unknown = associations - ASSOCIATIONS.keys
    raise ArgumentError, "Unknown associations: #{unknown.join(', ')}" if unknown.any?

    @games = games.where.not(wikidata_id: nil)
    @associations = associations
    @include_empty = include_empty
  end

  # The number of games that will be checked.
  delegate :count, to: :@games

  # Check every game and yield each association Wikidata doesn't have.
  #
  # @param [Proc] on_chunk called with the number of games in each chunk once
  #   it's been checked, e.g. to advance a progress bar.
  # @yieldparam [Result] result
  # @return [void]
  def each_result(on_chunk: nil)
    @games.in_batches(of: CHUNK_SIZE) do |batch|
      games = batch.pluck(:id, :wikidata_id, :name)
      game_ids = games.map(&:first)
      wikidata_values = fetch_values(games.map { |_, wikidata_id, _| wikidata_id }.uniq)

      @associations.each do |association|
        records_by_game = vglist_records(association, game_ids)

        games.each do |game_id, game_wikidata_id, game_name|
          property_values = wikidata_values.dig(game_wikidata_id, association)
          values = property_values&.dig(:values) || Set.new
          deprecated_values = property_values&.dig(:deprecated) || Set.new

          records_by_game.fetch(game_id, []).each do |record_id, record_name, record_wikidata_id|
            next if values.include?(record_wikidata_id)

            deprecated = deprecated_values.include?(record_wikidata_id)
            next if values.empty? && !@include_empty && !deprecated

            yield Result.new(
              association: association,
              game_id: game_id,
              game_name: game_name,
              game_wikidata_id: game_wikidata_id,
              record_id: record_id,
              record_name: record_name,
              record_wikidata_id: record_wikidata_id,
              wikidata_values: values.size,
              deprecated: deprecated
            )
          end
        end
      end

      on_chunk&.call(games.length)
    end
  end

  # Remove a reported association from its game. Join rows are destroyed and
  # series cleared through the models, so counter caches stay right and the
  # series change gets a PaperTrail version.
  #
  # @param [Result] result
  # @return [Boolean] whether anything was removed; false when the
  #   association is already gone
  def remove(result)
    config = ASSOCIATIONS.fetch(result.association)

    if config[:join]
      join_class = Game.reflect_on_association(config[:join]).klass
      foreign_key = join_class.reflect_on_association(config[:record]).foreign_key
      join_class.where(game_id: result.game_id, foreign_key => result.record_id).destroy_all.any?
    else
      # Locked, so a series changed by hand in the meantime isn't cleared.
      Game.transaction do
        game = Game.lock.find_by(id: result.game_id, series_id: result.record_id)
        next false if game.nil?

        # Skip validations: clearing the series can't make a game invalid, and
        # an older game that fails a newer validation (say, a long name) would
        # otherwise abort the whole run on the same game every time.
        game.series_id = nil
        game.save!(validate: false)
      end
    end
  end

  private

  # The game's associated records of one kind. Platforms, genres, engines,
  # companies and series all require a Wikidata ID.
  #
  # @return [Hash{Integer => Array<Array(Integer, String, Integer)>}] game ID
  #   => [[record ID, record name, record Wikidata ID], ...]
  def vglist_records(association, game_ids)
    config = ASSOCIATIONS.fetch(association)
    model = config[:record].to_s.classify.constantize
    table = model.table_name

    rows =
      if config[:join]
        Game.reflect_on_association(config[:join]).klass
            .joins(config[:record])
            .where(game_id: game_ids)
            .pluck(:game_id, "#{table}.id", "#{table}.name", "#{table}.wikidata_id")
      else
        Game.joins(config[:record])
            .where(id: game_ids)
            .pluck(:id, "#{table}.id", "#{table}.name", "#{table}.wikidata_id")
      end

    rows.group_by(&:first).transform_values { |game_rows| game_rows.map { |row| row.drop(1) } }
  end

  # Every value of the checked properties for the given items, split into
  # non-deprecated values and values Wikidata only has as deprecated
  # statements. A value with both a deprecated and a non-deprecated statement
  # counts as non-deprecated.
  #
  # @param [Array<Integer>] wikidata_ids
  # @return [Hash{Integer => Hash{Symbol => Hash{Symbol => Set<Integer>}}}]
  #   item => association => { values:, deprecated: } => value Wikidata IDs
  def fetch_values(wikidata_ids)
    association_by_property = @associations.index_by { |association| ASSOCIATIONS.fetch(association)[:property] }
    values = Hash.new do |hash, item|
      hash[item] = Hash.new { |props, association| props[association] = { values: Set.new, deprecated: Set.new } }
    end

    WikidataSparql.query(values_query(wikidata_ids, association_by_property.keys)).each do |row|
      item = qid_to_int(row[:item])
      value = qid_to_int(row[:value])
      association = association_by_property[row[:property].to_s]
      next unless item && value && association

      kind = row[:rank].to_s.end_with?('DeprecatedRank') ? :deprecated : :values
      values[item][association][kind] << value
    end

    values.each_value do |associations|
      associations.each_value { |sets| sets[:deprecated].subtract(sets[:values]) }
    end
  end

  # One row per item, property, value and rank. Uses statement nodes (p:/ps:)
  # rather than wdt: so normal-rank values that a preferred statement outranks
  # are still included, and deprecated statements come back with their rank.
  def values_query(wikidata_ids, properties)
    branches = properties.map do |property|
      %({ ?item p:#{property} ?statement. ?statement ps:#{property} ?value. BIND("#{property}" AS ?property) })
    end

    <<~SPARQL
      SELECT DISTINCT ?item ?property ?value ?rank WHERE {
        VALUES ?item { #{wikidata_ids.map { |id| "wd:Q#{id}" }.join(' ')} }
        #{branches.join("\n  UNION ")}
        ?statement wikibase:rank ?rank.
      }
    SPARQL
  end

  # @return [Integer, nil]
  def qid_to_int(uri)
    match = uri.to_s.match(%r{\Ahttp://www\.wikidata\.org/entity/Q(\d+)\z})
    match && match[1].to_i
  end
end
