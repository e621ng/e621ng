# frozen_string_literal: true

require "rails_helper"

RSpec.describe UsersController do
  # ---------------------------------------------------------------------------
  # GET /users — index
  # ---------------------------------------------------------------------------

  describe "GET /users" do
    it "returns 200 without a name param" do
      get users_path
      expect(response).to have_http_status(:ok)
    end

    context "with a name param matching an existing user" do
      let(:user) { create(:user) }

      it "redirects to the user profile" do
        get users_path(name: user.name)
        expect(response).to redirect_to(user_path(id: user.name))
      end
    end
  end

  # ---------------------------------------------------------------------------
  # GET /users/:id — show
  # ---------------------------------------------------------------------------

  describe "GET /users/:id" do
    let(:user) { create(:user) }

    it "returns 200 for HTML" do
      get user_path(user)
      expect(response).to have_http_status(:ok)
    end

    it "returns 200 with a JSON body containing the user id" do
      get user_path(user, format: :json)
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include("id" => user.id)
    end

    it "renders a copy button with the raw username" do
      named = create(:user, name: "copy_me_please")
      get user_path(named)
      button = Nokogiri::HTML(response.body).at_css(".user-card-name button.copy-button")
      expect(button["data-copy-text"]).to eq("copy_me_please")
    end

    it "renders mobile tabs with the first profile section active" do
      user.update_columns(profile_about: "about me", profile_artinfo: "art info")
      get user_path(user)
      doc = Nokogiri::HTML(response.body)
      expect(doc.css("#profile-tabs button[role=tab]").pluck("data-tab")).to eq(%w[about artinfo stats])
      expect(doc.at_css("#profile-about")).to have_attribute("data-active")
      expect(doc.at_css("#profile-artinfo")).not_to have_attribute("data-active")
      expect(doc.at_css("#profile-stats")).not_to have_attribute("data-active")
    end

    it "shows the stats without a tab row when the profile is empty" do
      get user_path(user)
      doc = Nokogiri::HTML(response.body)
      expect(doc.at_css("#profile-tabs")).to be_nil
      expect(doc.at_css("#profile-stats")).to have_attribute("data-active")
    end

    it "returns 404 for a non-existent user" do
      get user_path(id: 0)
      expect(response).to have_http_status(:not_found)
    end
  end

  # ---------------------------------------------------------------------------
  # GET /users/search
  # ---------------------------------------------------------------------------

  describe "GET /users/search" do
    it "returns 200" do
      get search_users_path
      expect(response).to have_http_status(:ok)
    end
  end

  # ---------------------------------------------------------------------------
  # GET /users/:id/upload_limit — logged_in_only
  # ---------------------------------------------------------------------------

  describe "GET /users/:id/upload_limit" do
    let(:user) { create(:user) }

    context "as anonymous" do
      it "redirects to the login page" do
        get upload_limit_user_path(user)
        expect(response).to redirect_to(new_session_path(url: upload_limit_user_path(user)))
      end
    end

    context "as the user themselves" do
      before { sign_in_as user }

      it "returns 200" do
        get upload_limit_user_path(user)
        expect(response).to have_http_status(:ok)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # GET /users/new
  # ---------------------------------------------------------------------------

  describe "GET /users/new" do
    it "returns 200 for anonymous" do
      get new_user_path
      expect(response).to have_http_status(:ok)
    end

    context "when turnstile is enabled" do
      before do
        allow(Danbooru.config.custom_configuration).to receive_messages(
          enable_turnstile?: true,
          turnstile_site_key: "test-site-key",
        )
      end

      it "renders the widget and its nonced script" do
        get new_user_path
        expect(response.body).to include('class="cf-turnstile" data-sitekey="test-site-key"')
        expect(response.body).to match(%r{<script[^>]+src="https://challenges\.cloudflare\.com/turnstile/v0/api\.js"[^>]+nonce=})
      end
    end

    context "when turnstile is disabled" do
      before { allow(Danbooru.config.custom_configuration).to receive(:enable_turnstile?).and_return(false) }

      it "does not render the widget" do
        get new_user_path
        expect(response.body).not_to include("cf-turnstile")
      end
    end

    context "when already logged in" do
      before { sign_in_as create(:user) }

      it "redirects back with a notice for HTML requests" do
        get new_user_path
        expect(response).to redirect_to(posts_path)
        expect(flash[:notice]).to include("already signed in")
      end

      it "returns 403 for JSON requests" do
        get new_user_path(format: :json)
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "when signups are disabled" do
      before do
        allow(Danbooru.config.custom_configuration).to receive(:enable_signups?).and_return(false)
      end

      # access_denied is called directly (not via PrivilegeError) for an anonymous user,
      # so the anonymous-GET path redirects to the login page rather than rendering 403.
      it "redirects to the login page" do
        get new_user_path
        expect(response).to redirect_to(new_session_path(url: new_user_path))
      end
    end
  end

  # ---------------------------------------------------------------------------
  # GET /users/me
  # ---------------------------------------------------------------------------

  describe "GET /users/me" do
    context "as anonymous" do
      it "returns 404" do
        get me_users_path
        expect(response).to have_http_status(:not_found)
      end
    end

    context "as a logged-in member" do
      let(:user) { create(:user) }

      before { sign_in_as user }

      it "redirects to the user profile" do
        get me_users_path
        expect(response).to redirect_to(user_path(user))
      end
    end
  end

  # ---------------------------------------------------------------------------
  # GET /users/home
  # ---------------------------------------------------------------------------

  describe "GET /users/home" do
    it "returns 200 for anonymous" do
      get home_users_path
      expect(response).to have_http_status(:ok)
    end

    context "as a logged-in member" do
      before { sign_in_as create(:user) }

      it "returns 200" do
        get home_users_path
        expect(response).to have_http_status(:ok)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # GET /users/:id/edit — logged_in_only
  # ---------------------------------------------------------------------------

  describe "GET /users/:id/edit" do
    let(:user) { create(:user) }

    context "as anonymous" do
      it "redirects to the login page" do
        get edit_user_path(user)
        expect(response).to redirect_to(new_session_path(url: edit_user_path(user)))
      end
    end

    context "as the user themselves" do
      before { sign_in_as user }

      it "returns 200" do
        get edit_user_path(user)
        expect(response).to have_http_status(:ok)
      end
    end

    # The edit action always loads User.find(CurrentUser.id), ignoring the URL's :id.
    # Any authenticated user therefore sees their own edit form, not a 403.
    context "as a different member navigating to another user's edit path" do
      let(:other) { create(:user) }

      before { sign_in_as other }

      it "renders the current user's own edit form" do
        get edit_user_path(user)
        expect(response).to have_http_status(:ok)
        expect(response.body).to include(other.name)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # GET /users/settings — section navigation
  # ---------------------------------------------------------------------------

  describe "GET /users/settings" do
    let(:user) { create(:user) }

    before { sign_in_as user }

    def settings_page(**params)
      get settings_users_path(params)
      Nokogiri::HTML(response.body)
    end

    def visible_sections(doc)
      doc.css(".settings-section:not([hidden])").pluck("data-section")
    end

    it "renders every section with only the first one visible" do
      doc = settings_page
      expect(doc.css(".settings-section").pluck("data-section")).to eq(%w[account profile posts filtering messages interface appearance device shortcuts developer])
      expect(visible_sections(doc)).to eq(%w[account])
    end

    it "shows the section named in the tab param" do
      doc = settings_page(tab: "posts")
      expect(visible_sections(doc)).to eq(%w[posts])
      expect(doc.at_css(".settings-nav-list a[aria-current]")["data-section"]).to eq("posts")
      expect(doc.at_css(".settings-nav-select option[selected]")["value"]).to eq("posts")
    end

    it "maps tab keys from the previous layout to their new sections" do
      expect(visible_sections(settings_page(tab: "basic"))).to eq(%w[account])
      expect(visible_sections(settings_page(tab: "advanced"))).to eq(%w[posts])
      expect(visible_sections(settings_page(tab: "apps"))).to eq(%w[account])
      expect(visible_sections(settings_page(tab: "blacklist"))).to eq(%w[filtering])
    end

    it "falls back to the first section for an unknown tab" do
      expect(visible_sections(settings_page(tab: "bogus"))).to eq(%w[account])
    end

    it "prefills the search from the find param" do
      expect(settings_page(find: "privacy").at_css(".settings-nav input[name=find]")["value"]).to eq("privacy")
    end

    it "keeps the navigation outside the settings form" do
      doc = settings_page
      expect(doc.at_css("form.settings-content .settings-nav")).to be_nil
      expect(doc.css("form.simple_form.settings-content .settings-section").size).to eq(10)
    end

    it "marks the device sections in the navigation" do
      doc = settings_page
      device = doc.css(".settings-nav-list a:has(.settings-nav-device)").pluck("data-section")
      expect(device).to eq(%w[appearance device shortcuts])
    end

    it "puts the account keyboard shortcut toggle in the shortcuts section" do
      doc = settings_page
      expect(doc.at_css("#settings-shortcuts input[name='user[enable_keyboard_navigation]']")).to be_present
      expect(doc.at_css("#settings-interface input[name='user[enable_keyboard_navigation]']")).to be_nil
      expect(doc.at_css("#settings-shortcuts [data-local-setting='Site.Hotkeys']")).to be_nil
      expect(doc.at_css("#settings-shortcuts [data-shortcut-settings]")).to be_present
    end

    it "marks the account settings that save on change" do
      doc = settings_page
      autosave = doc.css("settings-entry[autosave] [name^='user[']").pluck("name").uniq
      expect(autosave).to include("user[time_zone]", "user[per_page]", "user[hide_comments]", "user[enable_keyboard_navigation]")
      expect(autosave).not_to include("user[blacklisted_tags]", "user[profile_about]")
    end

    it "gives long-form settings their own Save button inside the settings form" do
      doc = settings_page
      fields = doc.css("form.settings-content settings-entry:has(button[type=submit][data-settings-save]) [name^='user[']").pluck("name").uniq
      expect(fields).to contain_exactly(
        "user[blacklisted_tags]", "user[favorite_tags]", "user[profile_about]", "user[profile_artinfo]",
        "user[custom_style]", "user[avatar_id]", "user[dmail_filter_attributes][id]", "user[dmail_filter_attributes][words]"
      )
      expect(doc.at_css("form.settings-content settings-submit")).to be_present
    end

    it "renders device settings without names, so the form never submits them" do
      controls = settings_page.css("[data-local-setting]")
      expect(controls).not_to be_empty
      expect(controls.pluck("name").compact).to be_empty
      expect(controls.pluck("disabled")).to all(be_present)
    end
  end

  describe "GET /users/settings as anonymous" do
    def settings_page(**params)
      get settings_users_path(params)
      Nokogiri::HTML(response.body)
    end

    it "renders only the device sections, without the settings form" do
      doc = settings_page
      expect(response).to have_http_status(:ok)
      expect(doc.css(".settings-section").pluck("data-section")).to eq(%w[appearance device shortcuts])
      expect(doc.css(".settings-section:not([hidden])").pluck("data-section")).to eq(%w[appearance])
      expect(doc.at_css("form.settings-content")).to be_nil
      expect(doc.at_css("settings-submit")).to be_nil
    end

    it "links to the login page and back" do
      doc = settings_page
      expect(doc.at_css(".settings-login-notice a")["href"]).to eq(new_session_path(url: settings_users_path))
    end

    it "falls back to the first device section for an account tab" do
      expect(settings_page(tab: "posts").css(".settings-section:not([hidden])").pluck("data-section")).to eq(%w[appearance])
    end

    it "shows the device section when asked" do
      expect(settings_page(tab: "device").css(".settings-section:not([hidden])").pluck("data-section")).to eq(%w[device])
    end

    it "offers a browser-stored keyboard shortcut toggle" do
      doc = settings_page(tab: "shortcuts")
      expect(doc.css(".settings-section:not([hidden])").pluck("data-section")).to eq(%w[shortcuts])
      expect(doc.at_css("#settings-shortcuts [data-local-setting='Site.Hotkeys']")).to be_present
      expect(doc.css("#settings-shortcuts [name^='user[']")).to be_empty
    end
  end

  # ---------------------------------------------------------------------------
  # GET /users/custom_style — member_only
  # ---------------------------------------------------------------------------

  # The view template is custom_style.css.erb, so authenticated requests use format :css
  # (as stylesheet_link_tag produces in the application layout).
  # access_denied only handles HTML and JSON formats, so the anonymous test uses HTML.
  describe "GET /users/custom_style" do
    context "as anonymous" do
      it "redirects to the login page" do
        get custom_style_users_path
        expect(response).to redirect_to(new_session_path(url: custom_style_users_path))
      end
    end

    context "as a member" do
      before { sign_in_as create(:user) }

      it "returns 200 with a CSS content type" do
        get custom_style_users_path(format: :css)
        expect(response).to have_http_status(:ok)
        expect(response.content_type).to include("text/css")
      end
    end
  end

  # ---------------------------------------------------------------------------
  # GET /users/avatar_menu — member_only (JSON only)
  # ---------------------------------------------------------------------------

  describe "GET /users/avatar_menu" do
    context "as anonymous" do
      it "returns 403 for JSON requests" do
        get avatar_menu_users_path(format: :json)
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "as a member" do
      before { sign_in_as create(:user) }

      it "returns 200 with the expected JSON keys" do
        get avatar_menu_users_path(format: :json)
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body.keys).to contain_exactly(
          "has_uploads", "has_favorites", "has_sets", "has_comments", "has_forums", "has_blips"
        )
      end
    end
  end

  # ---------------------------------------------------------------------------
  # GET /users/upload_tags — logged_in_only (JSON only)
  # ---------------------------------------------------------------------------

  describe "GET /users/upload_tags" do
    context "as anonymous" do
      it "returns 403 for JSON requests" do
        get upload_tags_users_path(format: :json)
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "as a member" do
      let(:user) { create(:user) }

      before do
        CurrentUser.user = user
        CurrentUser.ip_addr = "127.0.0.1"
        sign_in_as user
      end

      it "returns the user's favorite tags with types" do
        tag = create(:artist_tag, post_count: 5)
        user.update_column(:favorite_tags, tag.name)

        get upload_tags_users_path(format: :json)
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body["upload_tags"]).to eq([{ "name" => tag.name, "count" => 5, "category_id" => 1 }])
        expect(response.parsed_body["recent_tags"]).to eq([])
      end

      it "returns tags the user recently added" do
        tag = create(:tag)
        create(:post_version, tags: tag.name)

        get upload_tags_users_path(format: :json)
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body["recent_tags"].pluck("name")).to include(tag.name)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # POST /users — create
  # ---------------------------------------------------------------------------

  describe "POST /users" do
    let(:valid_params) do
      {
        user: {
          name: "signup_test_user",
          email: "signup_test_user@example.com",
          password: "hexerade",
          password_confirmation: "hexerade",
        },
      }
    end

    before do
      allow(Danbooru.config.custom_configuration).to receive_messages(
        enable_turnstile?: false,
        enable_sock_puppet_validation?: false,
      )
    end

    context "as anonymous with valid params" do
      it "creates the user and redirects" do
        expect { post users_path, params: valid_params }
          .to change(User, :count).by(1)
        expect(response).to have_http_status(:found)
      end

      it "logs the new user in with a session row" do
        expect { post users_path, params: valid_params }.to change(UserSession, :count).by(1)
        user = User.find_by(name: "signup_test_user")
        expect(session[:user_id]).to eq(user.id)
        expect(UserSession.find(session[:sid]).user).to eq(user)
        expect(SessionLoader.recently_authenticated?(session)).to be true
      end
    end

    context "when turnstile is enabled" do
      let(:turnstile_params) { valid_params.merge("cf-turnstile-response": "turnstile-token") }

      before do
        allow(Danbooru.config.custom_configuration).to receive(:enable_turnstile?).and_return(true)
      end

      it "creates the user when the challenge passes" do
        allow(TurnstileVerifier).to receive(:verify).and_return(true)
        expect { post users_path, params: turnstile_params }
          .to change(User, :count).by(1)
        expect(TurnstileVerifier).to have_received(:verify).with("turnstile-token", "127.0.0.1")
      end

      it "does not create the user when the challenge fails" do
        allow(TurnstileVerifier).to receive(:verify).and_return(false)
        expect { post users_path, params: turnstile_params }
          .not_to change(User, :count)
        expect(flash[:notice]).to eq("Sign up failed")
      end
    end

    context "as anonymous with a blank name" do
      let(:invalid_params) { valid_params.deep_merge(user: { name: "" }) }

      it "does not create a user" do
        expect { post users_path, params: invalid_params }
          .not_to change(User, :count)
      end
    end

    context "as a logged-in user" do
      before { sign_in_as create(:user) }

      it "returns 403" do
        post users_path, params: valid_params
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "when email verification is enabled" do
      before do
        allow(Danbooru.config.custom_configuration).to receive(:enable_email_verification?).and_return(true)
        ActionMailer::Base.deliveries.clear
      end

      it "sends a confirmation email" do
        expect { post users_path, params: valid_params }
          .to change { ActionMailer::Base.deliveries.count }.by(1)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # PATCH /users/:id — update (logged_in_only)
  # ---------------------------------------------------------------------------

  describe "PATCH /users/:id" do
    let(:user) { create(:user) }

    context "as anonymous" do
      it "redirects to the login page" do
        patch user_path(user), params: { user: { time_zone: "UTC" } }
        expect(response).to redirect_to(new_session_path)
      end
    end

    context "as the user themselves" do
      before { sign_in_as user }

      it "updates the user and redirects to settings" do
        patch user_path(user), params: { user: { time_zone: "UTC" } }
        expect(response).to redirect_to(settings_users_path)
        expect(user.reload.time_zone).to eq("UTC")
      end

      # The settings form without JavaScript submits every field at once
      it "saves a whole-form submission" do
        patch user_path(user), params: { user: {
          time_zone: "UTC", per_page: "100", hide_comments: "1", blacklisted_tags: "tag_a\ntag_b",
          dmail_filter_attributes: { words: "spam" },
        } }
        expect(response).to redirect_to(settings_users_path)
        user.reload
        expect([user.time_zone, user.per_page, user.hide_comments?, user.blacklisted_tags]).to eq(["UTC", 100, true, "tag_a\ntag_b"])
        expect(user.dmail_filter.words).to eq("spam")
      end

      it "shows validation errors on the next page" do
        patch user_path(user), params: { user: { per_page: "5000" } }
        expect(flash[:notice]).to include("Per page")
      end
    end

    # Settings autosave: one entry per request
    context "as JSON" do
      before { sign_in_as user }

      it "saves a single field" do
        patch user_path(user, format: :json), params: { user: { per_page: "150" } }
        expect(response).to have_http_status(:no_content)
        expect(user.reload.per_page).to eq(150)
      end

      it "unchecks a boolean through the hidden field alone" do
        user.update!(hide_comments: true)
        patch user_path(user, format: :json), params: { user: { hide_comments: "0" } }
        expect(response).to have_http_status(:no_content)
        expect(user.reload.hide_comments?).to be(false)
      end

      it "saves nested dmail filter words" do
        patch user_path(user, format: :json), params: { user: { dmail_filter_attributes: { id: "", words: "spam eggs" } } }
        expect(response).to have_http_status(:no_content)
        expect(user.reload.dmail_filter.words).to eq("spam eggs")
      end

      it "returns validation errors without leaving a flash message behind" do
        patch user_path(user, format: :json), params: { user: { per_page: "5000" } }
        expect(response).to have_http_status(:unprocessable_content)
        expect(response.parsed_body["errors"]).to include("per_page")
        expect(flash[:notice]).to be_nil
        expect(user.reload.per_page).not_to eq(5000)
      end

      it "saves valid blacklist_rules and syncs blacklisted_tags" do
        rules = [
          { name: "No Males", lines: ["male solo", "male -female"], type: "normal" },
          { name: "Safe Guard", lines: ["young -rating:s"], type: "protected" },
        ]

        patch user_path(user, format: :json), params: { user: { blacklist_rules: rules } }, as: :json

        expect(response).to have_http_status(:no_content)
        user.reload
        expect(user.blacklist_rules).to eq([
          { "name" => "No Males", "lines" => ["male solo", "male -female"], "type" => "normal" },
          { "name" => "Safe Guard", "lines" => ["young -rating:s"], "type" => "protected" },
        ])
        expect(user.blacklisted_tags).to eq("male solo\nmale -female\nyoung -rating:s")
      end

      it "accepts blacklist_rules serialized as a JSON string" do
        rules_json = [{ name: "From Form", lines: ["fox"], type: "protected" }].to_json

        patch user_path(user, format: :json), params: { user: { blacklist_rules: rules_json } }

        expect(response).to have_http_status(:no_content)
        user.reload
        expect(user.blacklist_rules).to eq([{ "name" => "From Form", "lines" => ["fox"], "type" => "protected" }])
        expect(user.blacklisted_tags).to eq("fox")
      end

      it "clears blacklist_rules and blacklisted_tags when given an empty array" do
        user.update!(blacklist_rules: [{ "name" => "Old", "lines" => ["fox"], "type" => "protected" }])

        patch user_path(user, format: :json), params: { user: { blacklist_rules: [] } }, as: :json

        expect(response).to have_http_status(:no_content)
        expect(user.reload.blacklist_rules).to eq([])
        expect(user.blacklisted_tags).to eq("")
      end

      it "prefers blacklist_rules when both blacklist_rules and blacklisted_tags are sent" do
        rules = [{ name: "JSON Wins", lines: ["wolf"], type: "protected" }]

        patch user_path(user, format: :json),
              params: { user: { blacklisted_tags: "legacy_only", blacklist_rules: rules } },
              as: :json

        expect(response).to have_http_status(:no_content)
        expect(user.reload.blacklist_rules).to eq([{ "name" => "JSON Wins", "lines" => ["wolf"], "type" => "protected" }])
        expect(user.blacklisted_tags).to eq("wolf")
      end

      it "returns 422 without overwriting existing rules on invalid blacklist_rules payloads" do
        existing = [{ "name" => "Keep", "lines" => ["fox"], "type" => "protected" }]
        user.update!(blacklist_rules: existing)

        [
          { user: { blacklist_rules: [{ name: "Bad", lines: [], type: "normal" }] } },
          { user: { blacklist_rules: [{ name: "Bad", lines: ["wolf"], type: "unknown" }] } },
          { user: { blacklist_rules: [{ name: "Bad", lines: "wolf", type: "normal" }] } },
          { user: { blacklist_rules: ["wolf"] } },
          { user: { blacklist_rules: "not valid json" } },
        ].each do |payload|
          patch user_path(user, format: :json), params: payload, as: :json
          expect(response).to have_http_status(:unprocessable_content)
          expect(response.parsed_body["errors"]).to include("blacklist_rules")
          expect(user.reload.blacklist_rules).to eq(existing)
        end
      end
    end

    context "when changing the password" do
      before do
        allow(RateLimiter).to receive(:new).and_return(instance_double(RateLimiter, throttled?: false, hit!: 1, reset!: nil))
        make_session(user)
      end

      it "keeps the current session and revokes every other one" do
        other = create(:user_session, user: user)
        current = UserSession.find(session[:sid])

        patch user_path(user), params: { user: { old_password: "hexerade", password: "hexerade1234", password_confirmation: "hexerade1234" } }

        expect(response).to redirect_to(settings_users_path)
        expect(user.reload.bcrypt_password == "hexerade1234").to be true
        expect(other.reload.revoked_reason).to eq("credential_change")
        expect(current.reload).to be_active
        expect(session[:ph]).to eq(user.password_token)

        get settings_users_path
        expect(response).to have_http_status(:ok)
      end
    end

    context "when changing the password with a wrong old password" do
      before { sign_in_as user }

      it "reports the error and keeps the existing password" do
        patch user_path(user), params: { user: { old_password: "not_the_password", password: "hexerade1234", password_confirmation: "hexerade1234" } }
        expect(response).to redirect_to(settings_users_path)
        expect(flash[:notice]).to include("Old password is incorrect")
        expect(user.reload.bcrypt_password == "hexerade").to be true
      end
    end

    # The update action always loads User.find(CurrentUser.id), ignoring the URL's :id.
    # Any authenticated user therefore updates their own profile, not another user's.
    context "as a different member navigating to another user's update path" do
      let(:other) { create(:user, time_zone: "UTC") }

      before { sign_in_as other }

      it "updates the current user's profile and leaves the target user unchanged" do
        patch user_path(user), params: { user: { time_zone: "Hawaii" } }
        expect(other.reload.time_zone).to eq("Hawaii")
        expect(user.reload.time_zone).not_to eq("Hawaii")
        expect(response).to redirect_to(settings_users_path)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # GET /users/:id/toggle_uploads — janitor_only
  # ---------------------------------------------------------------------------

  describe "GET /users/:id/toggle_uploads" do
    let(:target) { create(:user) }

    context "as a member" do
      before { sign_in_as create(:user) }

      it "returns 403" do
        get toggle_uploads_user_path(target)
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "as a staff member" do
      before { sign_in_as create(:staff_user) }

      it "returns 403" do
        get toggle_uploads_user_path(target)
        expect(response).to have_http_status(:forbidden)
      end
    end

    # is_janitor? is required inside the action to show the form.
    context "as a janitor when the target's uploads are enabled" do
      before { sign_in_as create(:janitor_user) }

      it "renders the disable-uploads form with status 200" do
        get toggle_uploads_user_path(target)
        expect(response).to have_http_status(:ok)
      end
    end

    context "as a janitor when the target's uploads are disabled" do
      let(:target) { create(:user, no_uploading: true) }

      before { sign_in_as create(:janitor_user) }

      it "re-enables uploads and redirects" do
        expect { get toggle_uploads_user_path(target) }
          .to change { target.reload.no_uploading }.from(true).to(false)
        expect(response).to redirect_to(user_path(target))
      end
    end
  end

  # ---------------------------------------------------------------------------
  # POST /users/:id/disable_uploads
  # (guarded by check_upload_disable_reason, which requires can_view_staff_notes?)
  # ---------------------------------------------------------------------------

  describe "POST /users/:id/disable_uploads" do
    let(:target) { create(:user) }

    context "as a member" do
      before { sign_in_as create(:user) }

      it "returns 403" do
        post disable_uploads_user_path(target), params: { staff_note: { body: "reason" } }
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "as a staff member" do
      before { sign_in_as create(:staff_user) }

      it "returns 403" do
        post disable_uploads_user_path(target), params: { staff_note: { body: "reason" } }
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "as a janitor" do
      before { sign_in_as create(:janitor_user) }

      context "when the target's uploads are already disabled" do
        let(:target) { create(:user, no_uploading: true) }

        it "redirects with an 'already disabled' notice" do
          post disable_uploads_user_path(target), params: { staff_note: { body: "reason" } }
          expect(response).to redirect_to(user_path(target))
          expect(flash[:notice]).to include("already disabled")
        end
      end

      context "when no reason is provided" do
        it "redirects back with a 'must include a reason' notice" do
          post disable_uploads_user_path(target), params: { staff_note: { body: "" } }
          expect(response).to redirect_to(toggle_uploads_user_path(target))
          expect(flash[:notice]).to include("must include a reason")
        end
      end

      context "with a valid reason" do
        it "disables uploads, creates a StaffNote, and redirects" do
          expect { post disable_uploads_user_path(target), params: { staff_note: { body: "Spamming uploads." } } }
            .to change(StaffNote, :count).by(1)
          expect(target.reload.no_uploading).to be true
          expect(response).to redirect_to(user_path(target))
        end
      end
    end
  end

  # ---------------------------------------------------------------------------
  # GET /users/:id/toggle_karma_free — janitor_only
  # ---------------------------------------------------------------------------

  describe "GET /users/:id/toggle_karma_free" do
    let(:target) { create(:user) }

    context "as a member" do
      before { sign_in_as create(:user) }

      it "returns 403" do
        get toggle_karma_free_user_path(target)
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "as a staff member" do
      before { sign_in_as create(:staff_user) }

      it "returns 403" do
        get toggle_karma_free_user_path(target)
        expect(response).to have_http_status(:forbidden)
      end
    end

    # is_janitor? is required inside the action to show the form.
    context "as a janitor when the target's uploads are enabled" do
      before do
        target.user_status.update!(upload_karma: 100)
        sign_in_as create(:janitor_user)
      end

      it "renders the disable-karma-free form with status 200" do
        get toggle_karma_free_user_path(target)
        expect(response).to have_http_status(:ok)
      end
    end

    context "as a janitor when the target's karma-free is disabled" do
      let(:target) { create(:user, no_karma_free: true) }

      before do
        target.user_status.update!(upload_karma: 100)
        sign_in_as create(:janitor_user)
      end

      it "re-enables karma-free and redirects" do
        expect { get toggle_karma_free_user_path(target) }
          .to change { target.reload.no_karma_free }.from(true).to(false)
        expect(response).to redirect_to(user_path(target))
      end
    end

    context "as a janitor when the target is below the karma-free threshold" do
      before { sign_in_as create(:janitor_user) }

      it "redirects with a 'not enough upload karma' notice" do
        get toggle_karma_free_user_path(target)
        expect(response).to redirect_to(user_path(target))
        expect(flash[:notice]).to include("not have enough upload karma")
      end
    end
  end

  # ---------------------------------------------------------------------------
  # POST /users/:id/disable_karma_free
  # ---------------------------------------------------------------------------

  describe "POST /users/:id/disable_karma_free" do
    let(:target) { create(:user) }

    context "as a member" do
      before { sign_in_as create(:user) }

      it "returns 403" do
        post disable_karma_free_user_path(target), params: { staff_note: { body: "reason" } }
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "as a staff member" do
      before { sign_in_as create(:staff_user) }

      it "returns 403" do
        post disable_karma_free_user_path(target), params: { staff_note: { body: "reason" } }
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "as a janitor" do
      before { sign_in_as create(:janitor_user) }

      context "when the target's karma-free is already disabled" do
        let(:target) { create(:user, no_karma_free: true) }

        it "redirects with an 'already disabled' notice" do
          post disable_karma_free_user_path(target), params: { staff_note: { body: "reason" } }
          expect(response).to redirect_to(user_path(target))
          expect(flash[:notice]).to include("already disabled")
        end
      end

      context "when no reason is provided" do
        it "redirects back with a 'must include a reason' notice" do
          post disable_karma_free_user_path(target), params: { staff_note: { body: "" } }
          expect(response).to redirect_to(toggle_karma_free_user_path(target))
          expect(flash[:notice]).to include("must include a reason")
        end
      end

      context "with a valid reason" do
        it "disables karma-free, creates a StaffNote, and redirects" do
          expect { post disable_karma_free_user_path(target), params: { staff_note: { body: "Spamming uploads." } } }
            .to change(StaffNote, :count).by(1)
          expect(target.reload.no_karma_free).to be true
          expect(response).to redirect_to(user_path(target))
        end
      end
    end
  end

  # ---------------------------------------------------------------------------
  # GET /users/:id/fix_counts — janitor_only
  # ---------------------------------------------------------------------------

  describe "GET /users/:id/fix_counts" do
    let(:user) { create(:user) }

    context "as a member" do
      before { sign_in_as create(:user) }

      it "returns 403" do
        get fix_counts_user_path(user)
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "as a janitor" do
      before { sign_in_as create(:janitor_user) }

      it "refreshes counts and redirects with a notice" do
        get fix_counts_user_path(user)
        expect(response).to redirect_to(user_path(user))
        expect(flash[:notice]).to eq("Counts have been refreshed")
      end
    end
  end

  # ---------------------------------------------------------------------------
  # POST /users/:id/flush_favorites — admin_only
  # ---------------------------------------------------------------------------

  describe "POST /users/:id/flush_favorites" do
    let(:user) { create(:user) }

    context "as a janitor" do
      before { sign_in_as create(:janitor_user) }

      it "returns 403" do
        post flush_favorites_user_path(user)
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "as an admin" do
      before { sign_in_as create(:admin_user) }

      it "enqueues FlushFavoritesJob, logs a ModAction, and redirects" do
        expect { post flush_favorites_user_path(user) }
          .to enqueue_sidekiq_job(FlushFavoritesJob).with(user.id)
          .and change(ModAction, :count).by(1)
        expect(ModAction.last[:values]).to include("user_id" => user.id)
        expect(response).to redirect_to(user_path(user))
      end
    end
  end
end
