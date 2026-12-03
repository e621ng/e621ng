# frozen_string_literal: true

require "rails_helper"

RSpec.describe UserSetting do
  let(:user) { create(:user) }

  describe "schema" do
    it "defaults settings to an empty object" do
      expect(described_class.create!(user: user).settings).to eq({})
    end

    it "requires a user" do
      expect { described_class.create!(user_id: 0) }.to raise_error(ActiveRecord::RecordInvalid, /User must exist/)
    end

    it "allows only one row per user" do
      described_class.create!(user: user)
      expect { described_class.create!(user: user) }.to raise_error(ActiveRecord::RecordNotUnique)
    end
  end

  describe ".valid_value?" do
    [
      ["posts_video_player", "native", true],
      ["posts_video_player", 1, false],
      ["site_events", true, true],
      ["site_events", false, true],
      ["site_events", "false", false], # No coercion
      ["posts_wiki_excerpt", 2, true],
      ["posts_wiki_excerpt", "2", false], # No coercion
      ["posts_video_auto_play", true, true],
      ["theme_logo", "a" * 256, true],
      ["theme_logo", "a" * 257, false],
      ["theme_logo", "é" * 128, true], # 256 bytes
      ["theme_logo", "é" * 129, false], # 258 bytes, though only 129 characters
      ["some_arbitrary_key", "anything", false],
    ].each do |key, value, expected|
      it "#{expected ? 'accepts' : 'rejects'} #{value.to_s.truncate(20).inspect} (#{value.to_s.bytesize} bytes) for #{key}" do
        expect(described_class.valid_value?(key, value)).to be(expected)
      end
    end
  end

  describe ".apply_changes!" do
    it "creates the settings row on first write and bumps the revision" do
      expect { described_class.apply_changes!(user, "posts_video_player" => "native") }
        .to change { user.reload.settings_revision }.by(1)

      expect(described_class.find_by!(user: user).settings).to eq("posts_video_player" => "native")
    end

    it "merges into existing settings, keeping explicitly chosen defaults" do
      described_class.apply_changes!(user, "posts_video_player" => "native")
      described_class.apply_changes!(user, "theme_gestures" => true)
      described_class.apply_changes!(user, "posts_video_player" => "custom")

      expect(described_class.find_by!(user: user).settings).to eq("posts_video_player" => "custom", "theme_gestures" => true)
    end

    it "returns the new revision and the full settings hash" do
      revision, settings = described_class.apply_changes!(user, "posts_video_player" => "native")

      expect(revision).to eq(user.reload.settings_revision)
      expect(settings).to eq("posts_video_player" => "native")
    end

    it "works for accounts that no longer pass validation, without touching updated_at" do
      user.update_columns(per_page: 9_999)
      updated_at = user.reload.updated_at

      described_class.apply_changes!(user, "posts_video_player" => "native")

      expect(user.reload.settings_revision).to eq(1)
      expect(user.updated_at).to eq(updated_at)
    end

    it "holds the user row lock while merging and bumping the revision" do
      allow(user).to receive(:with_lock).and_call_original
      described_class.apply_changes!(user, "posts_video_player" => "native")
      expect(user).to have_received(:with_lock)
    end

    it "re-reads the account under the lock, so writes through stale copies don't lose keys or revisions" do
      first = User.find(user.id)
      second = User.find(user.id)

      described_class.apply_changes!(first, "posts_video_player" => "native")
      described_class.apply_changes!(second, "theme_gestures" => true)

      expect(user.reload.settings_revision).to eq(2)
      expect(described_class.find_by!(user: user).settings).to eq("posts_video_player" => "native", "theme_gestures" => true)
    end

    context "when the account is deleted while a request waits for the lock" do
      include_context "as admin"

      it "refuses to recreate the settings" do
        waiting = User.find(user.id) # Loaded by the request before the deletion committed
        described_class.apply_changes!(user, "posts_video_player" => "native")
        UserDeletion.new(user, nil, admin_deletion: true).delete!
        revision = user.reload.settings_revision

        expect { described_class.apply_changes!(waiting, "posts_video_player" => "custom") }
          .to raise_error(User::PrivilegeError)

        expect(described_class.find_by(user: user)).to be_nil
        expect(user.reload.settings_revision).to eq(revision)
      end
    end
  end
end
