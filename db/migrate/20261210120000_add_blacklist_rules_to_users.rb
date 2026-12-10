# frozen_string_literal: true

class AddBlacklistRulesToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :blacklist_rules, :jsonb, null: false, default: []
  end
end
