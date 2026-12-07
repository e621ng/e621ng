# frozen_string_literal: true

class AddTopicIdAndIdIndexToForumPosts < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  INDEX_NAME = "index_forum_posts_on_topic_id_and_id"
  OLD_INDEX_NAME = "index_forum_posts_on_topic_id"

  def up
    # Serves topic pages (ordered by id) and ForumPost#topic_page_for (id <= ? counts).
    # Supersedes the single-column topic_id index.
    ForumPost.without_timeout do
      add_index :forum_posts, %i[topic_id id], name: INDEX_NAME, algorithm: :concurrently, if_not_exists: true
      remove_index :forum_posts, name: OLD_INDEX_NAME, algorithm: :concurrently, if_exists: true
    end
  end

  def down
    ForumPost.without_timeout do
      add_index :forum_posts, :topic_id, name: OLD_INDEX_NAME, algorithm: :concurrently, if_not_exists: true
      remove_index :forum_posts, name: INDEX_NAME, algorithm: :concurrently, if_exists: true
    end
  end
end
