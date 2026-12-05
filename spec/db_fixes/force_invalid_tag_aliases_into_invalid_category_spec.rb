# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/fixes/150_force_invalid_tag_aliases_into_invalid_category")

RSpec.describe Fixes::ForceInvalidTagAliasesIntoInvalidCategory do
  include_context "as admin"

  def run!
    expect { described_class.run }.to output.to_stdout
  end

  it "moves antecedents of active invalid_tag aliases into the invalid category" do
    ta = create(:active_tag_alias, antecedent_name: "fix_ant_#{SecureRandom.hex(4)}", consequent_name: Danbooru.config.invalid_tag_name)
    ta.antecedent_tag.update_columns(category: Tag.categories.species)

    run!

    expect(ta.antecedent_tag.reload.category).to eq(Tag.categories.invalid)
  end

  it "leaves antecedents of inactive or unrelated aliases alone" do
    pending_alias = create(:tag_alias, antecedent_name: "fix_ant_#{SecureRandom.hex(4)}", consequent_name: Danbooru.config.invalid_tag_name)
    other_alias = create(:active_tag_alias, antecedent_name: "fix_ant_#{SecureRandom.hex(4)}", consequent_name: "fix_con_#{SecureRandom.hex(4)}")
    pending_alias.antecedent_tag.update_columns(category: Tag.categories.species)
    other_alias.antecedent_tag.update_columns(category: Tag.categories.species)

    run!

    expect(pending_alias.antecedent_tag.reload.category).to eq(Tag.categories.species)
    expect(other_alias.antecedent_tag.reload.category).to eq(Tag.categories.species)
  end
end
