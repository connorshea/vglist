# frozen_string_literal: true

# Nullable because snapshots taken before this migration have no value for
# these counts.
class AddGameDetailCountsToStatistics < ActiveRecord::Migration[8.1]
  def change
    add_column :statistics, :games_with_developers, :bigint, null: true
    add_column :statistics, :games_with_publishers, :bigint, null: true
    add_column :statistics, :games_with_genres, :bigint, null: true
    add_column :statistics, :games_with_engines, :bigint, null: true
    add_column :statistics, :games_with_platforms, :bigint, null: true
  end
end
