# frozen_string_literal: true

class RemoveCommentsBodyExpressionIndex < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  # Body search now matches the stored comments.body_tsv column instead.
  def up
    remove_index :comments, name: "index_comments_on_to_tsvector_english_body", algorithm: :concurrently, if_exists: true
  end

  def down
    Comment.without_timeout do
      add_index :comments, "(to_tsvector('english', body))", name: "index_comments_on_to_tsvector_english_body",
                                                             using: :gin, algorithm: :concurrently, if_not_exists: true
    end
  end
end
