# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/fixes/152_backfill_user_blacklist_rules")

RSpec.describe Fixes::BackfillUserBlacklistRules do
  include_context "as admin"

  it "backfills users with empty blacklist_rules and non-blank blacklisted_tags" do
    user = create(:user)
    user.update_columns(blacklist_rules: [], blacklisted_tags: "spoilers\r\n\nguro\nfurry -rating:s")

    described_class.run

    expect(user.reload.blacklist_rules).to eq([
      { "name" => "", "lines" => ["spoilers"], "type" => "normal" },
      { "name" => "", "lines" => ["guro"], "type" => "normal" },
      { "name" => "", "lines" => ["furry -rating:s"], "type" => "normal" },
    ])
  end

  it "skips users that already have blacklist_rules" do
    existing = [{ "name" => "Keep", "lines" => ["spoilers"], "type" => "protected" }]
    user = create(:user, blacklist_rules: existing)

    described_class.run

    expect(user.reload.blacklist_rules).to eq(existing)
  end

  it "skips users with empty or whitespace-only blacklisted_tags" do
    empty_user = create(:user)
    blank_user = create(:user)
    nil_user = create(:user)
    empty_user.update_columns(blacklist_rules: [], blacklisted_tags: "")
    blank_user.update_columns(blacklist_rules: [], blacklisted_tags: "   \n  ")
    nil_user.update_columns(blacklist_rules: [], blacklisted_tags: nil)

    described_class.run

    expect(empty_user.reload.blacklist_rules).to eq([])
    expect(blank_user.reload.blacklist_rules).to eq([])
    expect(nil_user.reload.blacklist_rules).to eq([])
  end

  it "pages through more than one batch" do
    stub_const("#{described_class}::BATCH_SIZE", 1)
    users = create_list(:user, 3)
    users.each { |user| user.update_columns(blacklist_rules: [], blacklisted_tags: "fox\nwolf") }

    described_class.run

    users.each do |user|
      expect(user.reload.blacklist_rules).to eq([
        { "name" => "", "lines" => ["fox"], "type" => "normal" },
        { "name" => "", "lines" => ["wolf"], "type" => "normal" },
      ])
    end
  end
end
