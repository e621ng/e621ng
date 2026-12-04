# frozen_string_literal: true

class AddPostsUpdatedAtToPools < ActiveRecord::Migration[8.1]
  def change
    Pool.without_timeout do
      add_column(:pools, :posts_updated_at, :datetime, precision: nil)
      up_only { Pool.update_all("posts_updated_at = updated_at") }
      change_column_null(:pools, :posts_updated_at, false)
      add_index(:pools, :posts_updated_at)
    end
  end
end
