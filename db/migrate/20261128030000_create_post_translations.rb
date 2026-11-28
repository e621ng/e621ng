# frozen_string_literal: true

class CreatePostTranslations < ActiveRecord::Migration[8.1]
  def change
    create_table :post_translations do |t|
      t.references :post, null: false, type: :integer, foreign_key: true
      t.references :staff_file, null: false, foreign_key: true
      t.references :creator, null: false, type: :integer, foreign_key: { to_table: :users }
      t.string :language, null: false, limit: 2
      t.text :permission_reference, null: false
      t.datetime :published_at
      t.timestamps
    end

    add_index :post_translations, %i[post_id language], unique: true
  end
end
