# frozen_string_literal: true

require "rails_helper"

RSpec.describe Staff::UsersController do
  include_context "as admin"

  let(:moderator) { create(:moderator_user) }
  let(:admin)     { create(:admin_user) }
  let(:bd_staff)  { create(:bd_staff_user) }
  let(:user)      { create(:user) }

  # ---------------------------------------------------------------------------
  # GET /staff/users/:id/edit
  # ---------------------------------------------------------------------------

  describe "GET /staff/users/:id/edit" do
    it "redirects anonymous to the login page" do
      get edit_staff_user_path(user)
      expect(response).to redirect_to(new_session_path(url: edit_staff_user_path(user)))
    end

    it "returns 403 for a regular member" do
      sign_in_as user
      get edit_staff_user_path(user)
      expect(response).to have_http_status(:forbidden)
    end

    it "returns 200 for an admin" do
      sign_in_as admin
      get edit_staff_user_path(user)
      expect(response).to have_http_status(:ok)
    end
  end

  # ---------------------------------------------------------------------------
  # PATCH /staff/users/:id
  # ---------------------------------------------------------------------------

  describe "PATCH /staff/users/:id" do
    it "redirects anonymous to the login page" do
      patch staff_user_path(user), params: { user: { profile_about: "hello" } }
      expect(response).to redirect_to(new_session_path)
    end

    context "as admin" do
      before { sign_in_as admin }

      it "updates profile_about" do
        patch staff_user_path(user), params: { user: { profile_about: "new about" } }
        expect(user.reload.profile_about).to eq("new about")
      end

      it "updates profile_artinfo" do
        patch staff_user_path(user), params: { user: { profile_artinfo: "art info" } }
        expect(user.reload.profile_artinfo).to eq("art info")
      end

      it "updates base_upload_limit" do
        patch staff_user_path(user), params: { user: { base_upload_limit: 42 } }
        expect(user.reload.base_upload_limit).to eq(42)
      end

      context "with target_upload_slots" do
        before do
          allow(Danbooru.config.custom_configuration).to receive(:upload_slots_base).and_return(10)
          user.user_status.update_columns(post_replacement_rejected_count: 60)
        end

        it "sets the base upload limit so the user reaches the target" do
          patch staff_user_path(user), params: { user: { target_upload_slots: 10 } }
          # 10 + (60 / 4) = 25
          expect(user.reload.base_upload_limit).to eq(25)
          expect(User.find(user.id).upload_slots_max).to eq(10)
        end

        it "takes precedence over base_upload_limit" do
          patch staff_user_path(user), params: { user: { target_upload_slots: 10, base_upload_limit: 3 } }
          expect(user.reload.base_upload_limit).to eq(25)
        end

        it "logs a user_upload_limit_change ModAction" do
          patch staff_user_path(user), params: { user: { target_upload_slots: 10 } }
          mod = ModAction.where(action: "user_upload_limit_change").last
          expect(mod[:values]).to include("user_id" => user.id, "old_upload_limit" => 10, "new_upload_limit" => 25)
        end

        %w[abc 1.5 0x1A 10abc].each do |value|
          it "rejects #{value.inspect} without saving anything" do
            patch staff_user_path(user), params: { user: { target_upload_slots: value, profile_about: "changed" } }
            expect(response).to redirect_to(edit_staff_user_path(user))
            expect(flash[:alert]).to eq("Maximum upload slots must be a whole number")
            user.reload
            expect(user.base_upload_limit).to eq(10)
            expect(user.profile_about).not_to eq("changed")
          end
        end

        it "leaves the base unchanged when blank" do
          patch staff_user_path(user), params: { user: { target_upload_slots: "", profile_about: "x" } }
          expect(user.reload.base_upload_limit).to eq(10)
        end
      end

      it "updates enable_privacy_mode" do
        patch staff_user_path(user), params: { user: { enable_privacy_mode: true } }
        expect(user.reload.enable_privacy_mode).to be true
      end

      it "logs a user_text_change ModAction when profile_about changes" do
        patch staff_user_path(user), params: { user: { profile_about: "changed" } }
        expect(ModAction.last.action).to eq("user_text_change")
        expect(ModAction.last[:values]).to include("user_id" => user.id)
      end

      it "logs a user_text_change ModAction when profile_artinfo changes" do
        patch staff_user_path(user), params: { user: { profile_artinfo: "changed" } }
        expect(ModAction.last.action).to eq("user_text_change")
        expect(ModAction.last[:values]).to include("user_id" => user.id)
      end

      it "logs a user_custom_title_change ModAction with a new value" do
        user.update_columns(custom_title: "")
        patch staff_user_path(user), params: { user: { custom_title: "Title" } }
        mod = ModAction.last
        expect(mod.action).to eq("user_custom_title_change")
        expect(mod[:values]).to include("user_id" => user.id, "old_custom_title" => "", "new_custom_title" => "Title")
      end

      it "logs a user_custom_title_change ModAction with a different value" do
        user.update_columns(custom_title: "Previous")
        patch staff_user_path(user), params: { user: { custom_title: "Changed" } }
        mod = ModAction.last
        expect(mod.action).to eq("user_custom_title_change")
        expect(mod[:values]).to include("user_id" => user.id, "old_custom_title" => "Previous", "new_custom_title" => "Changed")
      end

      it "logs a user_custom_title_change ModAction with no value" do
        user.update_columns(custom_title: "Previous")
        patch staff_user_path(user), params: { user: { custom_title: "" } }
        mod = ModAction.last
        expect(mod.action).to eq("user_custom_title_change")
        expect(mod[:values]).to include("user_id" => user.id, "old_custom_title" => "Previous", "new_custom_title" => "")
      end

      it "does not log user_custom_title_change when unchanged" do
        user.update_columns(custom_title: "Existing")
        expect do
          patch staff_user_path(user), params: { user: { custom_title: "Existing" } }
        end.not_to(change { ModAction.where(action: "user_custom_title_change").count })
      end

      it "updates upload_karma and logs a user_karma_change ModAction" do
        user.user_status.update_columns(upload_karma: 5)
        patch staff_user_path(user), params: { user: { upload_karma: -20 } }
        expect(user.user_status.reload.upload_karma).to eq(-20)
        mod = ModAction.last
        expect(mod.action).to eq("user_karma_change")
        expect(mod[:values]).to include("user_id" => user.id, "old_karma" => 5, "new_karma" => -20)
      end

      it "does not log user_karma_change when karma is unchanged" do
        user.user_status.update_columns(upload_karma: 5)
        expect do
          patch staff_user_path(user), params: { user: { upload_karma: 5 } }
        end.not_to(change { ModAction.where(action: "user_karma_change").count })
      end

      it "records a staff_override ledger row for the karma change" do
        user.user_status.update_columns(upload_karma: 5)
        patch staff_user_path(user), params: { user: { upload_karma: -20 } }
        expect(UploadKarmaEvent.last).to have_attributes(
          user_id: user.id,
          post_id: nil,
          reason: "staff_override",
          delta: -25,
          balance: -20,
          extra_data: { "old_karma" => 5, "new_karma" => -20 },
        )
      end

      it "records no ledger row when karma is unchanged" do
        user.user_status.update_columns(upload_karma: 5)
        expect do
          patch staff_user_path(user), params: { user: { upload_karma: 5 } }
        end.not_to change(UploadKarmaEvent, :count)
      end

      it "grants can_upload_free and logs a user_flags_change ModAction" do
        patch staff_user_path(user), params: { user: { level: user.level, can_upload_free: "true" } }
        expect(user.reload.can_upload_free?).to be true
        mod = ModAction.where(action: "user_flags_change").last
        expect(mod[:values]).to include("user_id" => user.id, "added" => ["unlimited uploads"], "removed" => [])
      end

      it "revokes can_upload_free and logs a user_flags_change ModAction" do
        target = create(:user, can_upload_free: true)
        patch staff_user_path(target), params: { user: { level: target.level, can_upload_free: "false" } }
        expect(target.reload.can_upload_free?).to be false
        mod = ModAction.where(action: "user_flags_change").last
        expect(mod[:values]).to include("user_id" => target.id, "added" => [], "removed" => ["unlimited uploads"])
      end

      it "grants oauth_applications_beta and logs a user_flags_change ModAction" do
        patch staff_user_path(user), params: { user: { level: user.level, oauth_applications_beta: "true" } }
        expect(user.reload.oauth_applications_beta?).to be true
        mod = ModAction.where(action: "user_flags_change").last
        expect(mod[:values]).to include("user_id" => user.id, "added" => ["oauth applications beta"], "removed" => [])
      end

      it "revokes oauth_applications_beta and logs a user_flags_change ModAction" do
        target = create(:user, oauth_applications_beta: true)
        patch staff_user_path(target), params: { user: { level: target.level, oauth_applications_beta: "false" } }
        expect(target.reload.oauth_applications_beta?).to be false
        mod = ModAction.where(action: "user_flags_change").last
        expect(mod[:values]).to include("user_id" => target.id, "added" => [], "removed" => ["oauth applications beta"])
      end

      it "does not log user_flags_change when can_upload_free is unchanged" do
        expect do
          patch staff_user_path(user), params: { user: { level: user.level, can_upload_free: "false" } }
        end.not_to(change { ModAction.where(action: "user_flags_change").count })
      end

      it "creates a UserNameChangeRequest when a new name is given" do
        expect do
          patch staff_user_path(user), params: { user: { profile_about: "x", name: "brand_new_name_abc" } }
        end.to change(UserNameChangeRequest, :count).by(1)
        expect(UserNameChangeRequest.last.desired_name).to eq("brand_new_name_abc")
      end

      it "logs a user_name_change ModAction when name changes" do
        patch staff_user_path(user), params: { user: { profile_about: "x", name: "another_new_name_abc" } }
        expect(ModAction.where(action: "user_name_change").exists?).to be true
      end

      it "does not create a UserNameChangeRequest when the name is unchanged" do
        expect do
          patch staff_user_path(user), params: { user: { profile_about: "x", name: user.name } }
        end.not_to change(UserNameChangeRequest, :count)
      end

      it "does not create a UserNameChangeRequest when name param is absent" do
        expect do
          patch staff_user_path(user), params: { user: { profile_about: "x" } }
        end.not_to change(UserNameChangeRequest, :count)
      end

      it "does not allow a non-BD-staff admin to change email" do
        original_email = user.email
        patch staff_user_path(user), params: { user: { email: "hacker@example.com" } }
        expect(user.reload.email).to eq(original_email)
      end

      it "does not change verification status when user is not BD staff" do
        user.update_columns(email_verification_key: "somekey")
        patch staff_user_path(user), params: { user: { profile_about: "x", verified: "1" } }
        expect(user.reload.email_verification_key).to eq("somekey")
      end

      it "redirects to the user page with a notice on success" do
        patch staff_user_path(user), params: { user: { profile_about: "ok" } }
        expect(response).to redirect_to(user_path(user))
        expect(flash[:notice]).to eq("User updated")
      end
    end

    context "as bd_staff" do
      before { sign_in_as bd_staff }

      it "allows updating email" do
        patch staff_user_path(user), params: { user: { email: "valid@example.com" } }
        expect(user.reload.email).to eq("valid@example.com")
      end

      it "marks the user as verified when verified param is truthy" do
        user.update_columns(email_verification_key: "pending")
        patch staff_user_path(user), params: { user: { profile_about: "x", verified: "1" } }
        expect(user.reload.email_verification_key).to be_nil
      end

      it "marks the user as unverified when verified param is falsy" do
        user.update_columns(email_verification_key: nil)
        patch staff_user_path(user), params: { user: { profile_about: "x", verified: "0" } }
        expect(user.reload.email_verification_key).not_to be_nil
      end

      it "promotes a user to a new level" do
        patch staff_user_path(user), params: { user: { profile_about: "x", level: UserLevel::PRIVILEGED } }
        expect(user.reload.level).to eq(UserLevel::PRIVILEGED)
      end

      it "does not promote a restricted user" do
        banned_user = create(:banned_user)
        patch staff_user_path(banned_user), params: { user: { profile_about: "x", level: UserLevel::PRIVILEGED } }
        expect(banned_user.reload.level).not_to eq(UserLevel::PRIVILEGED)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # GET /staff/users/:id/edit_blacklist
  # ---------------------------------------------------------------------------

  describe "GET /staff/users/:id/edit_blacklist" do
    it "redirects anonymous to the login page" do
      get edit_blacklist_staff_user_path(user)
      expect(response).to redirect_to(new_session_path(url: edit_blacklist_staff_user_path(user)))
    end

    it "returns 403 for a regular member" do
      sign_in_as user
      get edit_blacklist_staff_user_path(user)
      expect(response).to have_http_status(:forbidden)
    end

    it "returns 200 for a moderator" do
      sign_in_as moderator
      get edit_blacklist_staff_user_path(user)
      expect(response).to have_http_status(:ok)
    end
  end

  # ---------------------------------------------------------------------------
  # POST /staff/users/:id/update_blacklist
  # ---------------------------------------------------------------------------

  describe "POST /staff/users/:id/update_blacklist" do
    it "redirects anonymous to the login page" do
      post update_blacklist_staff_user_path(user), params: { user: { blacklisted_tags: "tag1" } }
      expect(response).to redirect_to(new_session_path)
    end

    it "returns 403 for a moderator" do
      sign_in_as moderator
      post update_blacklist_staff_user_path(user), params: { user: { blacklisted_tags: "tag1" } }
      expect(response).to have_http_status(:forbidden)
    end

    context "as admin" do
      before { sign_in_as admin }

      it "updates blacklisted_tags" do
        post update_blacklist_staff_user_path(user), params: { user: { blacklisted_tags: "tag1 tag2" } }
        expect(user.reload.blacklisted_tags).to eq("tag1 tag2")
      end

      it "logs a user_blacklist_changed ModAction" do
        post update_blacklist_staff_user_path(user), params: { user: { blacklisted_tags: "tag1" } }
        expect(ModAction.last.action).to eq("user_blacklist_changed")
        expect(ModAction.last[:values]).to include("user_id" => user.id)
      end

      it "doesn't log a user_blacklist_changed ModAction when it's the user's own blacklist" do
        expect { post update_blacklist_staff_user_path(admin), params: { user: { blacklisted_tags: "tag1" } } }
          .not_to change(ModAction, :count)
        expect(admin.reload.blacklisted_tags).to eq("tag1")
      end

      it "redirects to edit_blacklist with a notice" do
        post update_blacklist_staff_user_path(user), params: { user: { blacklisted_tags: "tag1" } }
        expect(response).to redirect_to(edit_blacklist_staff_user_path(user))
        expect(flash[:notice]).to eq("Blacklist updated")
      end

      it "rebuilds blacklist_rules as unnamed normal rules when blacklisted_tags changes" do
        user.update!(blacklist_rules: [{ "name" => "Keep", "lines" => ["tag1"], "type" => "protected" }])
        post update_blacklist_staff_user_path(user), params: { user: { blacklisted_tags: "tag1\r\ntag2" } }

        expect(user.reload.blacklist_rules).to eq([
          { "name" => "", "lines" => ["tag1"], "type" => "normal" },
          { "name" => "", "lines" => ["tag2"], "type" => "normal" },
        ])
      end

      it "preserves rule names and protection when the submitted text is unchanged modulo CRLF" do
        rules = [{ "name" => "Keep", "lines" => %w[tag1 tag2], "type" => "protected" }]
        user.update!(blacklist_rules: rules)

        post update_blacklist_staff_user_path(user), params: { user: { blacklisted_tags: "tag1\r\ntag2" } }

        expect(user.reload.blacklist_rules).to eq(rules)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # GET /staff/users/:id/request_password_reset
  # ---------------------------------------------------------------------------

  describe "GET /staff/users/:id/request_password_reset" do
    it "redirects anonymous to the login page" do
      get request_password_reset_staff_user_path(user)
      expect(response).to redirect_to(new_session_path(url: request_password_reset_staff_user_path(user)))
    end

    it "returns 403 for a moderator" do
      sign_in_as moderator
      get request_password_reset_staff_user_path(user)
      expect(response).to have_http_status(:forbidden)
    end

    it "redirects to the confirm_password page when reauthentication is missing" do
      sign_in_as admin
      get request_password_reset_staff_user_path(user)
      expect(response).to redirect_to(confirm_password_session_path(url: request_password_reset_staff_user_path(user)))
    end

    it "returns 200 for an admin" do
      sign_in_as admin, reauthenticated: true
      get request_password_reset_staff_user_path(user)
      expect(response).to have_http_status(:ok)
    end

    it "returns 302 with an alert for a non-BD-staff admin when the target is staff" do
      staff_user = create(:janitor_user)
      sign_in_as admin, reauthenticated: true
      get request_password_reset_staff_user_path(staff_user)
      expect(response).to redirect_to(user_path(staff_user))
      expect(flash[:alert]).to eq("Only BD staff can request password resets for staff accounts")
    end

    it "returns 200 for a BD-staff admin when the target is staff" do
      staff_user = create(:janitor_user)
      sign_in_as bd_staff, reauthenticated: true
      get request_password_reset_staff_user_path(staff_user)
      expect(response).to have_http_status(:ok)
    end
  end

  # ---------------------------------------------------------------------------
  # POST /staff/users/:id/password_reset
  # ---------------------------------------------------------------------------

  describe "POST /staff/users/:id/password_reset" do
    it "redirects anonymous to the login page" do
      post password_reset_staff_user_path(user)
      expect(response).to redirect_to(new_session_path)
    end

    it "returns 403 for a moderator" do
      sign_in_as moderator
      post password_reset_staff_user_path(user)
      expect(response).to have_http_status(:forbidden)
    end

    it "redirects to the confirm_password page when reauthentication is missing" do
      sign_in_as admin
      post password_reset_staff_user_path(user), headers: { "HTTP_REFERER" => password_reset_staff_user_path(user) }
      expect(response).to redirect_to(confirm_password_session_path(url: password_reset_staff_user_path(user)))
    end

    it "returns 200 for an admin" do
      sign_in_as admin, reauthenticated: true
      post password_reset_staff_user_path(user)
      expect(response).to have_http_status(:ok)
    end

    it "returns 302 with an alert for a non-BD-staff admin when the target is staff" do
      staff_user = create(:janitor_user)
      sign_in_as admin, reauthenticated: true
      post password_reset_staff_user_path(staff_user), params: { admin: { password: "hexerade" } }, headers: { "HTTP_REFERER" => user_path(staff_user) }
      expect(response).to redirect_to(user_path(staff_user))
      expect(flash[:alert]).to eq("Only BD staff can request password resets for staff accounts")
    end

    it "returns 200 for a BD-staff admin when the target is staff" do
      staff_user = create(:janitor_user)
      sign_in_as bd_staff, reauthenticated: true
      post password_reset_staff_user_path(staff_user)
      expect(response).to have_http_status(:ok)
    end

    context "as an admin" do
      before { sign_in_as admin, reauthenticated: true }

      it "creates a UserPasswordResetNonce" do
        expect do
          post password_reset_staff_user_path(user)
        end.to change(UserPasswordResetNonce, :count).by(1)
      end

      it "logs a password_reset ModAction" do
        expect do
          post password_reset_staff_user_path(user)
        end.to change(ModAction.where(action: "password_reset"), :count).by(1)
        expect(ModAction.last[:values]).to include("user_id" => user.id, "invalidated" => false, "credentials_revoked" => false)

        expect do
          post password_reset_staff_user_path(user), params: { admin: { invalidate_old_password: "1" } }
        end.to change(ModAction.where(action: "password_reset"), :count).by(1)
        expect(ModAction.last[:values]).to include("user_id" => user.id, "invalidated" => true, "credentials_revoked" => true)
      end

      it "invalidates the old password when invalidate_old_password is truthy" do
        post password_reset_staff_user_path(user), params: {
          admin: { invalidate_old_password: "1" },
        }
        expect(user.reload.bcrypt_password_hash).to eq("*AC*")
      end

      it "revokes the user's login sessions only when invalidating the old password" do
        record = create(:user_session, user: user)
        post password_reset_staff_user_path(user)
        expect(record.reload).to be_active

        post password_reset_staff_user_path(user), params: { admin: { invalidate_old_password: "1" } }
        expect(record.reload.revoked_reason).to eq("staff")
      end

      it "replaces the user's existing nonces" do
        old_nonce = create(:user_password_reset_nonce, user: user)
        post password_reset_staff_user_path(user)
        expect(UserPasswordResetNonce.where(id: old_nonce.id)).not_to exist
        expect(UserPasswordResetNonce.where(user_id: user.id).count).to eq(1)
      end

      it "replaces the user's existing nonces when invalidating the old password" do
        old_nonce = create(:user_password_reset_nonce, user: user)
        post password_reset_staff_user_path(user), params: { admin: { invalidate_old_password: "1" } }
        expect(UserPasswordResetNonce.where(id: old_nonce.id)).not_to exist
        expect(UserPasswordResetNonce.where(user_id: user.id).count).to eq(1)
        expect(user.reload.bcrypt_password_hash).to eq("*AC*")
      end

      it "preserves the old password hash when invalidate_old_password is not set" do
        original_hash = user.bcrypt_password_hash
        post password_reset_staff_user_path(user)
        expect(user.reload.bcrypt_password_hash).to eq(original_hash)
      end

      describe "API credentials" do
        let(:oauth_app) do
          Doorkeeper::Application.create!(
            name: "third-party-app", redirect_uri: "http://localhost/cb",
            scopes: "openid full", owner: create(:user)
          )
        end
        let!(:api_key) { create(:api_key, user: user) }
        let!(:token) { Doorkeeper::AccessToken.create!(application: oauth_app, resource_owner_id: user.id, scopes: "openid full") }
        let!(:grant) do
          Doorkeeper::AccessGrant.create!(
            application: oauth_app, resource_owner_id: user.id, scopes: "openid full",
            expires_in: 600, redirect_uri: "http://localhost/cb"
          )
        end

        it "revokes API keys and OAuth credentials when invalidating the old password" do
          post password_reset_staff_user_path(user), params: { admin: { invalidate_old_password: "1" } }
          expect(user.api_keys.count).to eq(0)
          expect(User.authenticate_api_key(user.name, api_key.key)).to be_nil
          expect(token.reload.revoked?).to be true
          expect(grant.reload.revoked?).to be true
        end

        it "keeps 2FA when invalidating the old password" do
          create(:user_totp, user: user)
          post password_reset_staff_user_path(user), params: { admin: { invalidate_old_password: "1" } }
          expect(user.reload.totp).to be_present
        end

        it "leaves API credentials alone when invalidate_old_password is not set" do
          post password_reset_staff_user_path(user)
          expect(User.authenticate_api_key(user.name, api_key.key)).to be_present
          expect(token.reload.revoked?).to be false
          expect(grant.reload.revoked?).to be false
        end
      end
    end
  end

  # ---------------------------------------------------------------------------
  # POST /staff/users/:id/totp_reset
  # ---------------------------------------------------------------------------

  describe "POST /staff/users/:id/totp_reset" do
    let(:totp_user) { create(:user) }

    before { create(:user_totp, user: totp_user) }

    it "redirects anonymous to the login page" do
      post totp_reset_staff_user_path(totp_user)
      expect(response).to redirect_to(new_session_path)
    end

    it "returns 403 for a moderator" do
      sign_in_as moderator, reauthenticated: true
      post totp_reset_staff_user_path(totp_user)
      expect(response).to have_http_status(:forbidden)
    end

    it "removes 2FA, logs a mod action, and mails the user" do
      sign_in_as admin, reauthenticated: true
      ActionMailer::Base.deliveries.clear

      expect do
        post totp_reset_staff_user_path(totp_user)
      end.to change { ModAction.where(action: "totp_reset").count }.by(1)
      expect(ActionMailer::Base.deliveries.count).to eq(1)

      expect(response).to redirect_to(user_path(totp_user))
      expect(totp_user.reload.totp).to be_nil
    end

    it "revokes the user's login sessions, with or without a backing TOTP row" do
      sign_in_as admin, reauthenticated: true
      record = create(:user_session, user: totp_user)
      post totp_reset_staff_user_path(totp_user)
      expect(record.reload.revoked_reason).to eq("staff")

      UserTotp.set_user_flag(totp_user.id, true)
      stale = create(:user_session, user: totp_user)
      post totp_reset_staff_user_path(totp_user)
      expect(stale.reload.revoked_reason).to eq("staff")
    end

    it "refuses for a non-BD-staff admin when the target is staff" do
      staff_user = create(:janitor_user)
      create(:user_totp, user: staff_user)
      sign_in_as admin, reauthenticated: true
      post totp_reset_staff_user_path(staff_user)
      expect(response).to redirect_to(user_path(staff_user))
      expect(staff_user.reload.totp).to be_present
    end

    context "when the bit pref has drifted from row existence" do
      it "clears a stale flag that has no backing row" do
        totp_user.totp.delete # skips callbacks, leaving the flag set
        expect(totp_user.reload.totp_enabled?).to be(true)

        sign_in_as admin, reauthenticated: true
        post totp_reset_staff_user_path(totp_user)

        expect(response).to redirect_to(user_path(totp_user))
        expect(totp_user.reload.totp_enabled?).to be(false)
        expect(ModAction.where(action: "totp_reset").count).to eq(1)
      end

      it "destroys an orphaned row whose flag is unset" do
        UserTotp.set_user_flag(totp_user.id, false)
        expect(totp_user.reload.totp_enabled?).to be(false)

        sign_in_as admin, reauthenticated: true
        post totp_reset_staff_user_path(totp_user)

        expect(response).to redirect_to(user_path(totp_user))
        expect(totp_user.reload.totp).to be_nil
        expect(totp_user.totp_enabled?).to be(false)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # GET /staff/users/:id/anonymize
  # ---------------------------------------------------------------------------

  describe "GET /staff/users/:id/anonymize" do
    it "redirects anonymous to the login page" do
      get anonymize_staff_user_path(user)
      expect(response).to redirect_to(new_session_path(url: anonymize_staff_user_path(user)))
    end

    it "returns 403 for a non-BD-staff admin" do
      sign_in_as admin
      get anonymize_staff_user_path(user)
      expect(response).to have_http_status(:forbidden)
    end

    context "as bd_staff" do
      before { sign_in_as bd_staff }

      it "returns 200 for a normal user" do
        get anonymize_staff_user_path(user)
        expect(response).to have_http_status(:ok)
      end

      it "redirects with an alert when the target is a staff member" do
        staff = create(:janitor_user)
        get anonymize_staff_user_path(staff)
        expect(response).to redirect_to(user_path(staff))
        expect(flash[:alert]).to eq("Staff accounts cannot be deleted")
      end

      it "redirects with an alert when the account is already anonymized" do
        user.update_columns(name: "user_#{user.id}")
        get anonymize_staff_user_path(user)
        expect(response).to redirect_to(user_path(user))
        expect(flash[:alert]).to eq("User account has already been deleted")
      end
    end
  end

  # ---------------------------------------------------------------------------
  # POST /staff/users/:id/anonymize (anonymize_confirm)
  # ---------------------------------------------------------------------------

  describe "POST /staff/users/:id/anonymize" do
    it "redirects anonymous to the login page" do
      post anonymize_staff_user_path(user)
      expect(response).to redirect_to(new_session_path)
    end

    it "returns 403 for a non-BD-staff admin" do
      sign_in_as admin
      post anonymize_staff_user_path(user)
      expect(response).to have_http_status(:forbidden)
    end

    context "as bd staff without reauthentication" do
      before { sign_in_as bd_staff }

      it "redirects to the confirm_password page" do
        post anonymize_staff_user_path(user)
        expect(response).to redirect_to(confirm_password_session_path)
      end

      it "redirects to the confirm_password page with the referrer URL" do
        post anonymize_staff_user_path(user), headers: { "HTTP_REFERER" => user_path(user) }
        expect(response).to redirect_to(confirm_password_session_path(url: user_path(user)))
      end

      it "redirects to the confirm_password page when the referrer is malformed" do
        post anonymize_staff_user_path(user), headers: { "HTTP_REFERER" => "http://exa mple.com/foo" }
        expect(response).to redirect_to(confirm_password_session_path)
      end
    end

    context "as bd_staff with reauthentication" do
      before do
        sign_in_as bd_staff
        allow_any_instance_of(Staff::UsersController).to receive(:requires_reauthentication) # rubocop:disable RSpec/AnyInstance
      end

      it "redirects with an alert when the target is a staff member" do
        staff = create(:janitor_user)
        post anonymize_staff_user_path(staff)
        expect(response).to redirect_to(user_path(staff))
        expect(flash[:alert]).to eq("Staff accounts cannot be deleted")
      end

      it "redirects with an alert when the account is already anonymized" do
        user.update_columns(name: "user_#{user.id}")
        post anonymize_staff_user_path(user)
        expect(response).to redirect_to(user_path(user))
        expect(flash[:alert]).to eq("User account has already been deleted")
      end

      it "deletes the user account and redirects with a notice" do
        target = user
        original_name = target.name
        post anonymize_staff_user_path(target)
        expect(response).to redirect_to(user_path(target))
        expect(flash[:notice]).to eq("User account '#{original_name}' deleted successfully")
      end

      it "redirects with an alert on UserDeletion::ValidationError" do
        deletion_spy = instance_spy(UserDeletion)
        allow(deletion_spy).to receive(:delete!).and_raise(UserDeletion::ValidationError, "Cannot delete this account")
        allow(UserDeletion).to receive(:new).and_return(deletion_spy)
        post anonymize_staff_user_path(user)
        expect(response).to redirect_to(user_path(user))
        expect(flash[:alert]).to eq("Cannot delete this account")
      end
    end
  end
end
