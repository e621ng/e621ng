# frozen_string_literal: true

class AddUserIndexesToPostSetsBlipsAndWikiPageVersions < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  # None of these per-user lookups had a usable index:
  # - post_sets: "add to set" list (for_select), set creation limits, Wrapped
  # - blips: hourly blip throttle, profile blip search, Wrapped
  # - wiki_page_versions: hourly wiki edit throttle, history search by updater, Wrapped
  INDEXES = [
    [:post_sets, %i[creator_id], "index_post_sets_on_creator_id"],
    [:blips, %i[creator_id created_at], "index_blips_on_creator_id_and_created_at"],
    [:wiki_page_versions, %i[updater_id updated_at], "index_wiki_page_versions_on_updater_id_and_updated_at"],
  ].freeze

  def up
    ApplicationRecord.without_timeout do
      INDEXES.each do |table, columns, name|
        add_index table, columns, name: name, algorithm: :concurrently, if_not_exists: true
      end
    end
  end

  def down
    INDEXES.each do |table, _columns, name|
      remove_index table, name: name, algorithm: :concurrently, if_exists: true
    end
  end
end
