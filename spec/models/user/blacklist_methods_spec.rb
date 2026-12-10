# frozen_string_literal: true

require "rails_helper"

RSpec.describe User do
  describe "blacklist_rules" do
    describe "normalization and validation" do
      it "normalizes rule names, lines, and syncs blacklisted_tags" do
        user = build(
          :user,
          blacklist_rules: [
            { "name" => "  Keep Me  ", "lines" => ["  male solo  ", "", "   ", "male -female\r\n~fox"], "type" => "normal" },
            { "name" => "   ", "lines" => ["young -rating:s # comment"], "type" => "protected" },
            { "lines" => ["score:<0"], "type" => "normal" },
          ],
        )

        expect(user).to be_valid
        expect(user.blacklist_rules).to eq([
          { "name" => "Keep Me", "lines" => ["male solo", "male -female", "~fox"], "type" => "normal" },
          { "name" => "", "lines" => ["young -rating:s # comment"], "type" => "protected" },
          { "name" => "", "lines" => ["score:<0"], "type" => "normal" },
        ])
        expect(user.blacklisted_tags).to eq("male solo\nmale -female\n~fox\nyoung -rating:s # comment\nscore:<0")
      end

      it "accepts symbol keys when assigned in Ruby and normalizes them to strings" do
        user = build(:user, blacklist_rules: [{ name: "Test", lines: ["wolf"], type: "protected" }])

        expect(user).to be_valid
        expect(user.blacklist_rules).to eq([{ "name" => "Test", "lines" => ["wolf"], "type" => "protected" }])
        expect(user.blacklisted_tags).to eq("wolf")
      end

      it "allows duplicate rule names and duplicate lines across different rules" do
        user = build(
          :user,
          blacklist_rules: [
            { "name" => "Same", "lines" => %w[fox fox], "type" => "normal" },
            { "name" => "Same", "lines" => %w[fox wolf], "type" => "protected" },
          ],
        )

        expect(user).to be_valid
        expect(user.blacklist_rules).to eq([
          { "name" => "Same", "lines" => ["fox"], "type" => "normal" },
          { "name" => "Same", "lines" => %w[fox wolf], "type" => "protected" },
        ])
        expect(user.blacklisted_tags).to eq("fox\nwolf")
      end

      it "clears blacklisted_tags when given an empty rules array" do
        user = create(:user, blacklisted_tags: "fox\nwolf")
        user.update!(blacklist_rules: [])

        expect(user.reload.blacklist_rules).to eq([])
        expect(user.blacklisted_tags).to eq("")
      end

      it "resolves active tag aliases within rule lines and deduplicates resulting lines" do
        CurrentUser.scoped(create(:admin_user), "127.0.0.1") do
          create(:active_tag_alias, antecedent_name: "old_tag_a", consequent_name: "new_tag")
          create(:active_tag_alias, antecedent_name: "old_tag_b", consequent_name: "new_tag")
        end

        user = build(
          :user,
          blacklist_rules: [
            { "name" => "Aliased", "lines" => ["old_tag_a -other", "old_tag_a", "old_tag_b"], "type" => "protected" },
          ],
        )

        expect(user).to be_valid
        expect(user.blacklist_rules).to eq([
          { "name" => "Aliased", "lines" => ["new_tag -other", "new_tag"], "type" => "protected" },
        ])
        expect(user.blacklisted_tags).to eq("new_tag -other\nnew_tag")
      end

      it "rejects non-array blacklist_rules" do
        ["invalid", { "name" => "x" }, nil].each do |value|
          user = build(:user, blacklist_rules: value)
          expect(user).not_to be_valid
          expect(user.errors[:blacklist_rules]).to be_present
        end
      end

      it "rejects non-object entries" do
        user = build(:user, blacklist_rules: ["fox"])
        expect(user).not_to be_valid
        expect(user.errors[:blacklist_rules]).to be_present
      end

      it "rejects unknown rule types" do
        user = build(:user, blacklist_rules: [{ "name" => "", "lines" => ["fox"], "type" => "locked" }])
        expect(user).not_to be_valid
        expect(user.errors[:blacklist_rules]).to be_present
      end

      it "rejects non-string rule names" do
        user = build(:user, blacklist_rules: [{ "name" => 123, "lines" => ["fox"], "type" => "normal" }])
        expect(user).not_to be_valid
        expect(user.errors[:blacklist_rules]).to be_present
      end

      it "rejects rules without lines or with only empty/prefix-only lines" do
        [[], ["", "   "], ["-"], ["~"]].each do |lines|
          user = build(:user, blacklist_rules: [{ "name" => "Empty", "lines" => lines, "type" => "normal" }])
          expect(user).not_to be_valid
          expect(user.errors[:blacklist_rules]).to be_present
        end
      end

      it "rejects rules with non-array lines or non-string line entries" do
        ["fox", [123]].each do |lines|
          user = build(:user, blacklist_rules: [{ "name" => "Bad", "lines" => lines, "type" => "normal" }])
          expect(user).not_to be_valid
          expect(user.errors[:blacklist_rules]).to be_present
        end
      end

      it "enforces the 150,000 character limit via blacklisted_tags" do
        user = build(
          :user,
          blacklist_rules: [{ "name" => "Too Long", "lines" => ["a" * 150_001], "type" => "normal" }],
        )

        expect(user).not_to be_valid
        expect(user.errors[:blacklisted_tags]).to be_present
      end
    end

    describe "legacy sync and write precedence" do
      it "rebuilds blacklist_rules as unnamed normal rules when only blacklisted_tags changes" do
        user = create(
          :user,
          blacklist_rules: [{ "name" => "Keep", "lines" => ["fox"], "type" => "protected" }],
        )

        user.update!(blacklisted_tags: "wolf\n\n  bear  \n-")

        expect(user.reload.blacklist_rules).to eq([
          { "name" => "", "lines" => ["wolf"], "type" => "normal" },
          { "name" => "", "lines" => ["bear"], "type" => "normal" },
        ])
        expect(user.blacklisted_tags).to eq("wolf\nbear")
      end

      it "preserves names and protection when blacklisted_tags is reassigned with CRLF line endings matching existing content" do
        user = create(
          :user,
          blacklist_rules: [{ "name" => "Keep", "lines" => %w[fox wolf], "type" => "protected" }],
        )

        user.update!(blacklisted_tags: "fox\r\nwolf")

        expect(user.reload.blacklist_rules).to eq([
          { "name" => "Keep", "lines" => %w[fox wolf], "type" => "protected" },
        ])
      end

      it "prefers blacklist_rules when both blacklist_rules and blacklisted_tags are provided" do
        user = create(
          :user,
          blacklist_rules: [{ "name" => "Keep", "lines" => ["fox"], "type" => "protected" }],
        )

        user.update!(
          blacklisted_tags: "ignored_tag",
          blacklist_rules: [{ "name" => "Keep", "lines" => ["fox"], "type" => "protected" }],
        )

        expect(user.reload.blacklist_rules).to eq([
          { "name" => "Keep", "lines" => ["fox"], "type" => "protected" },
        ])
        expect(user.blacklisted_tags).to eq("fox")
      end

      it "respects blacklist_rules precedence regardless of attribute order on a new change" do
        user = create(:user)
        user.update!(
          blacklist_rules: [{ "name" => "Modern", "lines" => ["cat"], "type" => "protected" }],
          blacklisted_tags: "legacy",
        )

        expect(user.reload.blacklist_rules).to eq([
          { "name" => "Modern", "lines" => ["cat"], "type" => "protected" },
        ])
        expect(user.blacklisted_tags).to eq("cat")
      end
    end

    describe "#effective_blacklist_rules" do
      it "returns stored blacklist_rules when present" do
        user = build(
          :user,
          blacklist_rules: [{ "name" => "Custom", "lines" => ["fox"], "type" => "protected" }],
        )
        user.valid?

        expect(user.effective_blacklist_rules).to eq([
          { "name" => "Custom", "lines" => ["fox"], "type" => "protected" },
        ])
      end

      it "lazily builds normal rules from legacy blacklisted_tags when blacklist_rules is empty" do
        user = create(:user)
        user.update_columns(blacklist_rules: [], blacklisted_tags: "fox\r\n\nwolf -rating:s")

        expect(user.effective_blacklist_rules).to eq([
          { "name" => "", "lines" => ["fox"], "type" => "normal" },
          { "name" => "", "lines" => ["wolf -rating:s"], "type" => "normal" },
        ])
      end
    end

    describe "#is_blacklisting_user?" do
      it "matches users blacklisted inside protected or normal rules" do
        target = create(:user)
        user = create(
          :user,
          blacklist_rules: [{ "name" => "Users", "lines" => ["user:#{target.name}"], "type" => "protected" }],
        )

        expect(user.is_blacklisting_user?(target)).to be true
      end
    end
  end
end
