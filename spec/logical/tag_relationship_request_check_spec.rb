# frozen_string_literal: true

require "rails_helper"

RSpec.describe TagRelationshipRequestCheck do
  include_context "as member"

  def check(klass, antecedent, consequent)
    described_class.new(klass, antecedent, consequent).as_json
  end

  def warning_messages(result)
    result[:warnings].pluck(:message)
  end

  describe "normalization and tag info" do
    it "normalizes the names like the request does" do
      result = check(TagAlias, "  Some Tag ", "other_tag")
      expect(result[:antecedent_name]).to eq("some_tag")
    end

    it "reports existing tags with their post count and category" do
      create(:species_tag, name: "chk_fox", post_count: 42)
      result = check(TagImplication, "chk_fox", "chk_canine")

      expect(result[:antecedent]).to include(name: "chk_fox", exists: true, post_count: 42, category: 5, category_name: "species")
      expect(result[:consequent]).to include(name: "chk_canine", exists: false, post_count: 0, category: nil)
    end

    it "does not create tags, even with a category prefix" do
      create(:tag, name: "chk_prefixed", category: 0)

      expect { check(TagAlias, "artist:chk_prefixed", "chk_brand_new") }.not_to change(Tag, :count)
      expect(Tag.find_by(name: "chk_prefixed").category).to eq(0)
    end

    it "skips warnings and related requests when a name is missing" do
      result = check(TagAlias, "chk_only_one", "")
      expect(result[:warnings]).to be_empty
      expect(result[:related]).to be_empty
    end
  end

  describe "errors" do
    it "returns a single message for identical tags" do
      expect(check(TagImplication, "chk_same", "chk_same")[:errors]).to eq(["Pick two different tags"])
    end

    it "includes tag name validation errors without the attribute prefix" do
      errors = check(TagAlias, "-chk_dash", "chk_ok")[:errors]
      expect(errors).to include("'-chk_dash' cannot begin with a dash ('-')")
    end

    it "names an existing alias of the antecedent instead of 'has already been taken'" do
      existing = create(:tag_alias, antecedent_name: "chk_old", consequent_name: "chk_target")
      result = check(TagAlias, "chk_old", "chk_elsewhere")

      expect(result[:errors]).to eq(["chk_old is already aliased to chk_target (##{existing.id}, pending)"])
      expect(result[:related]).to include(include(type: "alias", id: existing.id, note: "Blocks this request"))
    end

    it "flags a duplicate implication" do
      existing = create(:active_tag_implication, antecedent_name: "chk_cat", consequent_name: "chk_felid")
      expect(check(TagImplication, "chk_cat", "chk_felid")[:errors]).to eq(["This implication has already been requested (##{existing.id}, active)"])
    end

    it "ignores deleted relationships for duplicates but lists them as previous requests" do
      old = create(:deleted_tag_implication, antecedent_name: "chk_cat", consequent_name: "chk_felid")
      result = check(TagImplication, "chk_cat", "chk_felid")

      expect(result[:errors]).to be_empty
      expect(result[:related]).to include(include(id: old.id, note: "Previously requested"))
    end

    it "explains an alias that already exists in the opposite direction" do
      create(:active_tag_alias, antecedent_name: "chk_kitty", consequent_name: "chk_domestic_cat")
      result = check(TagAlias, "chk_domestic_cat", "chk_kitty")

      expect(result[:errors]).to include("chk_kitty is already aliased to chk_domestic_cat, so this alias would go the opposite way")
    end

    it "names the target when the alias consequent is itself aliased" do
      create(:active_tag_alias, antecedent_name: "chk_kitty", consequent_name: "chk_domestic_cat")
      result = check(TagAlias, "chk_kitten", "chk_kitty")

      expect(result[:errors]).to include("chk_kitty is itself aliased to chk_domestic_cat, and aliases cannot be chained")
    end

    it "explains circular implications in plain words" do
      create(:active_tag_implication, antecedent_name: "chk_fox", consequent_name: "chk_canine")
      result = check(TagImplication, "chk_canine", "chk_fox")

      expect(result[:errors]).to include("chk_fox already implies chk_canine, so this would create a loop")
      expect(result[:related]).to include(include(type: "implication", note: "Request in the opposite direction"))
    end
  end

  describe "warnings" do
    it "suggests swapping an alias that would move a big tag into a tiny one" do
      create(:tag, name: "chk_big", post_count: 500)
      create(:tag, name: "chk_tiny", post_count: 3)
      result = check(TagAlias, "chk_big", "chk_tiny")

      swap = result[:warnings].find { |w| w[:action]&.dig(:label) == "Swap the tags" }
      expect(swap[:action]).to include(antecedent_name: "chk_tiny", consequent_name: "chk_big")
    end

    it "does not suggest swapping an alias to a new tag (a rename)" do
      create(:tag, name: "chk_big", post_count: 500)
      result = check(TagAlias, "chk_big", "chk_renamed")

      expect(result[:warnings].pluck(:action).compact).to be_empty
      expect(warning_messages(result)).to include(match(/chk_renamed has no posts/))
    end

    it "suggests swapping an implication whose consequent has far fewer posts" do
      create(:tag, name: "chk_general", post_count: 500)
      create(:tag, name: "chk_specific", post_count: 20)
      result = check(TagImplication, "chk_general", "chk_specific")

      expect(warning_messages(result)).to include(match(/did you mean the other way around/))
    end

    it "does not suggest swapping an implication to a somewhat under-tagged general tag" do
      create(:tag, name: "chk_domestic_cat", post_count: 100)
      create(:tag, name: "chk_felid", post_count: 20)

      expect(check(TagImplication, "chk_domestic_cat", "chk_felid")[:warnings]).to be_empty
    end

    it "does not warn about a well-formed implication" do
      create(:tag, name: "chk_specific", post_count: 20)
      create(:tag, name: "chk_general", post_count: 100)

      expect(check(TagImplication, "chk_specific", "chk_general")[:warnings]).to be_empty
    end

    it "warns about mismatched alias categories" do
      create(:artist_tag, name: "chk_artist", post_count: 5)
      create(:tag, name: "chk_general", post_count: 5)

      expect(warning_messages(check(TagAlias, "chk_artist", "chk_general"))).to include(match(/artist category.*general category/))
    end

    it "offers the alias target when the implication consequent is aliased" do
      create(:active_tag_alias, antecedent_name: "chk_kitty", consequent_name: "chk_domestic_cat")
      result = check(TagImplication, "chk_tabby", "chk_kitty")

      expect(result[:errors]).to include("chk_kitty is aliased to another tag and cannot be implicated")
      expect(result[:warnings].pluck(:action)).to include(include(antecedent_name: "chk_tabby", consequent_name: "chk_domestic_cat"))
    end
  end

  describe "related bulk update requests" do
    it "lists pending BURs that touch both tags in either direction" do
      bur = create(:bulk_update_request, script: "imply chk_bur_b -> chk_bur_a")
      create(:bulk_update_request, script: "alias chk_bur_a -> chk_bur_other")

      result = check(TagAlias, "chk_bur_a", "chk_bur_b")
      expect(result[:related].select { |r| r[:type] == "bulk_update_request" }.pluck(:id)).to eq([bur.id])
    end
  end
end
