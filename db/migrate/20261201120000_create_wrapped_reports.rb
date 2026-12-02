# frozen_string_literal: true

class CreateWrappedReports < ActiveRecord::Migration[8.1]
  def change
    create_table :wrapped_reports do |t|
      t.integer :user_id, null: false
      t.integer :year, null: false
      t.string :status, null: false, default: "pending"
      t.jsonb :data
      t.integer :schema_version, null: false, default: 0
      t.boolean :final, null: false, default: false
      t.datetime :generated_at
      t.timestamps
    end

    add_index :wrapped_reports, %i[user_id year], unique: true
    add_foreign_key :wrapped_reports, :users, column: :user_id, on_delete: :cascade
  end
end
