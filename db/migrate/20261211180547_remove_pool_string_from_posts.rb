# frozen_string_literal: true

# Post#pool_string has been ignored by ActiveRecord since #2432;
# posts.pool_ids replaced it for pools, and sets keep no post-side state.
class RemovePoolStringFromPosts < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def up
    ApplicationRecord.without_timeout do
      remove_index :posts, name: :index_posts_on_pool_string_tokens, algorithm: :concurrently, if_exists: true
      remove_column :posts, :pool_string
    end
  end

  # Restores the schema only; the tokens are not rebuilt.
  def down
    ApplicationRecord.without_timeout do
      add_column :posts, :pool_string, :text, default: "", null: false
      add_index :posts, "string_to_array(pool_string, ' ')", name: :index_posts_on_pool_string_tokens, using: :gin, algorithm: :concurrently
    end
  end
end
