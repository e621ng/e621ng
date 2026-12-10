# frozen_string_literal: true

require "rails_helper"

RSpec.describe UserBlueprint do
  let(:user) { create(:user) }

  def render(target, viewer:, view: :default)
    CurrentUser.user = viewer
    described_class.render_as_hash(target, view: view)
  end

  describe "default view" do
    it "uses the legacy names for predicate methods" do
      result = render(user, viewer: create(:user))
      expect(result).to include(
        id:                 user.id,
        name:               user.name,
        level_string:       user.level_string,
        upload_karma_free:  user.upload_karma_free?,
        is_verified:        user.is_verified?,
        has_cropped_avatar: user.has_cropped_avatar?,
      )
    end

    it "shows account settings only to the user themselves" do
      expect(render(user, viewer: create(:user))).not_to include(:email, :blacklisted_tags, :blacklist_rules, :has_mail)
      expect(render(user, viewer: user)).to include(email: user.email, blacklist_rules: user.blacklist_rules, has_mail: user.has_mail?)
    end

    it "does not treat an unsaved user as the anonymous viewer's own record" do
      expect(render(User.new, viewer: User.anonymous)).not_to include(:email, :blacklisted_tags, :blacklist_rules, :last_logged_in_at)
      expect(render(User.anonymous, viewer: User.anonymous, view: :full)).not_to include(:email, :flag_count)
    end

    it "shows last_logged_in_at to the user and admins only" do
      expect(render(user, viewer: create(:moderator_user))).not_to have_key(:last_logged_in_at)
      expect(render(user, viewer: create(:admin_user))).to have_key(:last_logged_in_at)
      expect(render(user, viewer: user)).to have_key(:last_logged_in_at)
    end

    it "never includes flag_count or full-view counters" do
      result = render(user, viewer: create(:admin_user))
      expect(result).not_to include(:flag_count, :comment_count, :profile_about)
    end
  end

  describe "full view" do
    describe "flag_count" do
      before { user.user_status.update_columns(post_flag_count: 4) }

      it "is hidden from anonymous callers and other members" do
        expect(render(user, viewer: User.anonymous, view: :full)).not_to have_key(:flag_count)
        expect(render(user, viewer: create(:user), view: :full)).not_to have_key(:flag_count)
      end

      it "is shown to the user themselves and staff" do
        expect(render(user, viewer: user, view: :full)).to include(flag_count: 4)
        expect(render(user, viewer: create(:staff_user), view: :full)).to include(flag_count: 4)
      end
    end

    describe "favorite_count" do
      let(:private_user) { create(:user, enable_privacy_mode: true) }

      it "is shown for users without privacy mode" do
        user.user_status.update_columns(favorite_count: 3)
        expect(render(user, viewer: User.anonymous, view: :full)).to include(favorite_count: 3)
      end

      it "is null for privacy-mode users when viewed by other members and janitors" do
        expect(render(private_user, viewer: User.anonymous, view: :full)).to include(favorite_count: nil)
        expect(render(private_user, viewer: create(:janitor_user), view: :full)).to include(favorite_count: nil)
      end

      it "is shown for privacy-mode users to themselves and moderators" do
        private_user.user_status.update_columns(favorite_count: 5)
        expect(render(private_user, viewer: private_user, view: :full)).to include(favorite_count: 5)
        expect(render(private_user, viewer: create(:moderator_user), view: :full)).to include(favorite_count: 5)
      end

      it "is null for restricted users" do
        allow(user).to receive(:is_restricted?).and_return(true)
        expect(render(user, viewer: create(:user), view: :full)).to include(favorite_count: nil)
      end
    end
  end

  describe "User#as_json" do
    it "uses the default view" do
      CurrentUser.user = create(:admin_user)
      json = user.as_json
      expect(json.keys).to eq(described_class.render_as_hash(user).keys.map(&:to_s))
      expect(json).not_to have_key("flag_count")
    end
  end
end
