# frozen_string_literal: true

# Stands in for Wikidata's query service in specs for WikidataExternalIdSync.
# Answers its values query for the items listed in the query's VALUES.
#
#   fake = FakeWikidataExternalIds.new(100 => { 'P5794' => ['portal-2'] }, 101 => { 'P1733' => [['620', :preferred]] })
#   allow(WikidataSparql).to receive(:query) { |sparql| fake.query(sparql) }
#
# Each item maps property IDs to values; a value is a string, or [string, rank]
# where rank is :preferred, :normal (the default) or :deprecated. Every listed
# item has an "instance of" statement; items not listed, and items in `gone`,
# don't exist (like deleted or redirected items). Items in `untyped` have their
# external IDs but no "instance of" statement.
class FakeWikidataExternalIds
  ENTITY = 'http://www.wikidata.org/entity/Q'
  RANKS = {
    preferred: 'http://wikiba.se/ontology#PreferredRank',
    normal: 'http://wikiba.se/ontology#NormalRank',
    deprecated: 'http://wikiba.se/ontology#DeprecatedRank'
  }.freeze

  attr_reader :queries

  def initialize(items = {}, gone: [], untyped: [])
    @items = items
    @gone = gone
    @untyped = untyped
    @queries = []
  end

  def query(sparql)
    @queries << sparql
    ids = sparql[/VALUES \?item \{([^}]*)\}/, 1].scan(/wd:Q(\d+)/).flatten.map(&:to_i)
    properties = sparql.scan(/BIND\("(P\d+)" AS \?property\)/).flatten

    ids.flat_map do |id|
      next [] if @gone.include?(id) || !@items.key?(id)

      (@untyped.include?(id) ? [] : [{ item: "#{ENTITY}#{id}", property: 'P31' }]) +
        @items[id].slice(*properties).flat_map do |property, values|
          values.filter_map do |value, rank|
            rank ||= :normal
            next if rank == :deprecated

            { item: "#{ENTITY}#{id}", property: property, value: value, rank: RANKS.fetch(rank) }
          end
        end
    end
  end
end
