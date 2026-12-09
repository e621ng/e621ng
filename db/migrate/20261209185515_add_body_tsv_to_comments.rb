# frozen_string_literal: true

class AddBodyTsvToComments < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def up
    Comment.without_timeout do
      # Existing rows stay NULL until backfilled (see db/fixes/151).
      add_column :comments, :body_tsv, :tsvector, if_not_exists: true

      # Only fires when body is written, so votes and score updates don't re-parse it.
      execute <<~SQL # rubocop:disable Rails/SquishedSQLHeredocs -- keeps the function readable in structure.sql
        CREATE OR REPLACE FUNCTION comments_body_tsv_trigger() RETURNS trigger LANGUAGE plpgsql AS $$
        BEGIN
            NEW.body_tsv := to_tsvector('english'::regconfig, COALESCE(NEW.body, ''));
            RETURN NEW;
        END;
        $$
      SQL
      execute <<~SQL.squish
        CREATE OR REPLACE TRIGGER comments_body_tsv_update BEFORE INSERT OR UPDATE OF body ON comments
        FOR EACH ROW EXECUTE FUNCTION comments_body_tsv_trigger()
      SQL

      add_index :comments, :body_tsv, using: :gin, algorithm: :concurrently, if_not_exists: true
    end
  end

  def down
    Comment.without_timeout do
      remove_index :comments, :body_tsv, algorithm: :concurrently, if_exists: true
      execute "DROP TRIGGER IF EXISTS comments_body_tsv_update ON comments"
      execute "DROP FUNCTION IF EXISTS comments_body_tsv_trigger()"
      remove_column :comments, :body_tsv, if_exists: true
    end
  end
end
