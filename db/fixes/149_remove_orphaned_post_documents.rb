# frozen_string_literal: true

# Removes posts from the OpenSearch index that no longer exist in the database.
module Fixes
  class RemoveOrphanedPostDocuments
    BATCH_SIZE = 10_000

    def self.run
      store = Post.document_store
      checked = 0
      removed = 0
      last_id = nil

      loop do
        body = {
          size: BATCH_SIZE,
          _source: false,
          sort: [{ id: "asc" }],
          query: { match_all: {} },
        }
        body[:search_after] = [last_id] if last_id

        hits = store.client.search(index: store.index_name, body: body)["hits"]["hits"]
        break if hits.empty?

        ids = hits.map { |hit| hit["_id"].to_i }
        last_id = hits.last["sort"].first
        checked += ids.size

        missing = ids - Post.where(id: ids).pluck(:id)
        next if missing.empty?

        puts "Removing #{missing.size} posts: #{missing.join(', ')}"
        store.client.bulk(body: missing.map { |id| { delete: { _index: store.index_name, _id: id } } })
        removed += missing.size
      end

      puts "Done. Checked: #{checked}, Removed: #{removed}."
    end
  end
end

Fixes::RemoveOrphanedPostDocuments.run unless Rails.env.test?
