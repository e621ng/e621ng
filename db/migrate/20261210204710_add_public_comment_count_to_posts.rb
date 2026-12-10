# frozen_string_literal: true

class AddPublicCommentCountToPosts < ActiveRecord::Migration[8.1]
  # Existing rows stay NULL ("not backfilled yet", Post#public_comment_count falls back to comment_count)
  # until db/fixes/152_backfill_public_comment_count.rb fills them. New posts start at 0.
  def change
    add_column :posts, :public_comment_count, :integer
    change_column_default :posts, :public_comment_count, from: nil, to: 0
  end
end
