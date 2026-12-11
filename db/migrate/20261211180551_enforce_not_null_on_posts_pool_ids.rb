# frozen_string_literal: true

# Important: db/fixes/141_backfill_post_pool_ids.rb (FULL=1) must have run first.
class EnforceNotNullOnPostsPoolIds < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  CONSTRAINT = "posts_pool_ids_not_null"

  # Same pattern as EnforceNotNullOnLegacyColumns: a validated CHECK lets
  # SET NOT NULL skip the full-table scan under ACCESS EXCLUSIVE.
  def up
    ApplicationRecord.without_timeout do
      add_check_constraint :posts, "pool_ids IS NOT NULL", name: CONSTRAINT, validate: false
      validate_check_constraint :posts, name: CONSTRAINT
      change_column_null :posts, :pool_ids, false
      remove_check_constraint :posts, name: CONSTRAINT
    end
  end

  def down
    change_column_null :posts, :pool_ids, true
  end
end
