# frozen_string_literal: true

# Backfills comments.body_tsv for comments created before the column existed.
# New and edited comments are kept up to date by the comments_body_tsv_update trigger.
#
# Only rows where body_tsv IS NULL are processed, so the run is resumable.
module Fixes
  class BackfillCommentBodyTsv
    BATCH_SIZE = 10_000

    def self.run
      updated = 0

      Comment.without_timeout do
        Comment.where(body_tsv: nil).in_batches(of: BATCH_SIZE) do |batch|
          updated += batch.update_all("body_tsv = to_tsvector('english'::regconfig, COALESCE(body, ''))")
          sleep(0.1) # bound replica lag / let autovacuum breathe

          puts "Updated #{updated} comments" unless Rails.env.test?
        end
      end

      puts "Done. Updated #{updated} comments" unless Rails.env.test?
    end
  end
end

Fixes::BackfillCommentBodyTsv.run unless Rails.env.test?
