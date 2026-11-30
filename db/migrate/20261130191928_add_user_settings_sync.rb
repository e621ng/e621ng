# frozen_string_literal: true

class AddUserSettingsSync < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :settings_revision, :integer, null: false, default: 0

    create_table :user_settings do |t|
      t.references :user, null: false, foreign_key: true, index: { unique: true }
      t.jsonb :settings, null: false, default: {}
      t.timestamps
    end
  end
end
