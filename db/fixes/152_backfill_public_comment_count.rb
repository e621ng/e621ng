# frozen_string_literal: true

# Fills posts.public_comment_count (non-hidden comments) for rows the migration left NULL,
# then reindexes posts with hidden comments, the only ones whose indexed comment_count changes.
# Rows set by Comment callbacks in the meantime are already correct and are skipped.
# Resumable: only NULL rows are written.
module Fixes
  class BackfillPublicCommentCount
    BATCH_SIZE = 10_000

    def self.run
      updated = 0
      max_id = Post.maximum(:id) || 0

      Post.without_timeout do
        (0..max_id).step(BATCH_SIZE) do |from|
          updated += Post.where(id: from...(from + BATCH_SIZE), public_comment_count: nil)
                         .update_all("public_comment_count = #{Post::PUBLIC_COMMENT_COUNT_SQL}")
          sleep(0.1) # bound replica lag / let autovacuum breathe
          puts "Updated #{updated} posts (through id #{from + BATCH_SIZE - 1})" unless Rails.env.test?
        end

        post_ids = Comment.where(is_hidden: true).distinct.pluck(:post_id)
        puts "Reindexing #{post_ids.size} posts with hidden comments" unless Rails.env.test?
        post_ids.each_slice(1_000) do |ids|
          Post.where(id: ids).find_each { |post| post.update_index(queue: :low_prio) }
        end
      end

      puts "Done. Updated #{updated} posts" unless Rails.env.test?
    end
  end
end

Fixes::BackfillPublicCommentCount.run unless Rails.env.test?
