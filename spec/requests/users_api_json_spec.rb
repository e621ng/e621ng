# frozen_string_literal: true

require "rails_helper"

# Exact key sets exposed by the user JSON endpoints, per viewer.
RSpec.describe "Users JSON API" do
  let(:public_keys) do
    %w[
      id created_at name level base_upload_limit upload_karma upload_karma_free
      post_upload_count post_update_count note_update_count
      is_banned can_approve_posts can_upload_free
      level_string avatar_id is_verified has_cropped_avatar
    ]
  end
  let(:self_keys) do
    %w[
      blacklist_users description_collapsed_initially
      hide_comments show_hidden_comments show_post_statistics
      receive_email_notifications enable_keyboard_navigation enable_privacy_mode
      enable_auto_complete enable_safe_mode
      disable_responsive_mode no_flagging disable_user_dmails
      enable_compact_uploader replacements_beta forum_notification_dot
      oauth_applications_beta
      updated_at email last_logged_in_at last_forum_read_at
      recent_tags comment_threshold default_image_size
      favorite_tags blacklisted_tags blacklist_rules time_zone per_page
      custom_style favorite_count
      api_regen_multiplier api_burst_limit remaining_api_limit
      statement_timeout favorite_limit
      tag_query_limit has_mail unread_dmail_count
    ]
  end
  let(:full_keys) do
    %w[
      wiki_page_version_count artist_version_count pool_version_count
      forum_post_count comment_count
      positive_feedback_count neutral_feedback_count negative_feedback_count
      upload_slots profile_about profile_artinfo
    ]
  end

  let(:target) { create(:user) }
  let(:private_target) { create(:user, enable_privacy_mode: true) }

  def keys_for(path)
    get path
    expect(response).to have_http_status(:ok)
    response.parsed_body.keys
  end

  describe "GET /users/:id.json" do
    it "shows public fields to anonymous callers, without flag_count" do
      expect(keys_for(user_path(target, format: :json)))
        .to match_array(public_keys + full_keys + %w[favorite_count])
    end

    it "nulls favorite_count of a privacy-mode user for anonymous callers" do
      expect(keys_for(user_path(private_target, format: :json)))
        .to match_array(public_keys + full_keys + %w[favorite_count])
      expect(response.parsed_body["favorite_count"]).to be_nil
    end

    it "shows the same to another member" do
      sign_in_as create(:user)
      expect(keys_for(user_path(target, format: :json)))
        .to match_array(public_keys + full_keys + %w[favorite_count])
      expect(keys_for(user_path(private_target, format: :json)))
        .to match_array(public_keys + full_keys + %w[favorite_count])
      expect(response.parsed_body["favorite_count"]).to be_nil
    end

    it "shows everything to the user themselves" do
      sign_in_as private_target
      expect(keys_for(user_path(private_target, format: :json)))
        .to match_array(public_keys + self_keys + full_keys + %w[flag_count])
    end

    it "adds flag_count for staff, but nulls a privacy-mode favorite_count" do
      sign_in_as create(:staff_user)
      expect(keys_for(user_path(private_target, format: :json)))
        .to match_array(public_keys + full_keys + %w[flag_count favorite_count])
      expect(response.parsed_body["favorite_count"]).to be_nil
    end

    it "shows favorite_count of a privacy-mode user to moderators" do
      private_target.user_status.update_columns(favorite_count: 7)
      sign_in_as create(:moderator_user)
      expect(keys_for(user_path(private_target, format: :json)))
        .to match_array(public_keys + full_keys + %w[flag_count favorite_count])
      expect(response.parsed_body["favorite_count"]).to eq(7)
    end

    it "adds last_logged_in_at for admins" do
      sign_in_as create(:admin_user)
      expect(keys_for(user_path(target, format: :json)))
        .to match_array(public_keys + full_keys + %w[flag_count favorite_count last_logged_in_at])
    end

    it "returns the counter values" do
      target.user_status.update_columns(post_flag_count: 3)
      sign_in_as create(:staff_user)
      get user_path(target, format: :json)
      expect(response.parsed_body).to include("id" => target.id, "name" => target.name, "flag_count" => 3)
    end
  end

  describe "GET /users.json" do
    before { target }

    def row_for(user)
      get users_path(format: :json, search: { id: user.id })
      expect(response).to have_http_status(:ok)
      response.parsed_body.find { |r| r["id"] == user.id }
    end

    it "shows only public fields to anonymous callers" do
      expect(row_for(target).keys).to match_array(public_keys)
    end

    it "shows private fields only on the caller's own row" do
      sign_in_as target
      expect(row_for(target).keys).to match_array(public_keys + self_keys)
    end

    it "adds last_logged_in_at for admins" do
      sign_in_as create(:admin_user)
      expect(row_for(target).keys).to match_array(public_keys + %w[last_logged_in_at])
    end
  end

  describe "GET /users/me.json" do
    it "shows only the public full view to anonymous callers" do
      expect(keys_for(me_users_path(format: :json)))
        .to match_array(public_keys + full_keys + %w[favorite_count])
      expect(response.parsed_body).to include("id" => nil, "level_string" => "Anonymous")
    end

    it "shows the full self view" do
      sign_in_as target
      expect(keys_for(me_users_path(format: :json)))
        .to match_array(public_keys + self_keys + full_keys + %w[flag_count])
    end
  end

  describe "GET /users/:id/upload_limit.json" do
    it "hides flag_count from another member" do
      sign_in_as create(:user)
      expect(keys_for(upload_limit_user_path(target, format: :json)))
        .to match_array(public_keys + full_keys + %w[favorite_count])
    end

    it "shows flag_count to the user themselves" do
      sign_in_as target
      expect(keys_for(upload_limit_user_path(target, format: :json)))
        .to match_array(public_keys + self_keys + full_keys + %w[flag_count])
    end
  end

  describe "GET /users/new.json" do
    it "shows only public fields for the unsaved user" do
      allow(Danbooru.config.custom_configuration).to receive(:enable_signups?).and_return(true)
      expect(keys_for(new_user_path(format: :json))).to match_array(public_keys)
    end
  end
end
