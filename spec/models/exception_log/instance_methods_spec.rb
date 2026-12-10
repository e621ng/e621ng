# frozen_string_literal: true

require "rails_helper"

# --------------------------------------------------------------------------- #
#                      ExceptionLog Instance Methods                           #
# --------------------------------------------------------------------------- #

RSpec.describe ExceptionLog do
  include_context "as admin"

  def make_log(overrides = {})
    create(:exception_log, **overrides)
  end

  # ---------------------------------------------------------------------------
  # #user
  # ---------------------------------------------------------------------------

  describe "#user" do
    context "when user_id column is set (modern record)" do
      it "returns the associated user" do
        user = create(:user)
        log  = make_log(user_id: user.id)
        expect(log.user).to eq(user)
      end
    end

    context "when user_id is nil and extra_params has no user_id (anonymous)" do
      it "returns nil" do
        log = make_log(user_id: nil, extra_params: {})
        expect(log.user).to be_nil
      end
    end

    context "when user_id column is nil but extra_params contains a user_id (legacy record)" do
      it "falls back to looking up the user from extra_params" do
        user = create(:user)
        log  = make_log(user_id: user.id, extra_params: { "user_id" => user.id })
        # Simulate a legacy record: clear the user_id column without touching extra_params
        log.update_columns(user_id: nil)

        expect(log.user).to eq(user)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # #viewable_message and #viewable_extra_params
  # ---------------------------------------------------------------------------

  describe "#viewable_message" do
    it "returns the full message for admins" do
      log = make_log(message: "Error from 1.2.3.4 and admin@example.com")
      expect(log.viewable_message).to eq("Error from 1.2.3.4 and admin@example.com")
    end

    context "when not admin" do
      include_context "as member"

      it "scrubs IPs and emails from the message" do
        log = make_log(message: "Error from 1.2.3.4 and admin@example.com")
        expect(log.viewable_message).to eq("Error from [IP PROTECTED] and [EMAIL PROTECTED]")
      end
    end
  end

  describe "#viewable_extra_params" do
    let(:raw_extra) do
      {
        "user_agent" => "MyAwesomeBot/1.2.3.4 (by User1234)",
        "note" => "Contact user@example.com 1.2.3.4",
        "nested" => { "inner" => "admin@example.com 4.3.2.1" },
      }
    end

    it "returns raw extra params for admins" do
      log = make_log(extra_params: raw_extra)
      expect(log.viewable_extra_params).to eq(raw_extra)
    end

    context "when not admin" do
      include_context "as member"

      it "preserves the user agent but scrubs emails and IPs in other fields" do
        log = make_log(extra_params: raw_extra)
        ve = log.viewable_extra_params

        expect(ve["user_agent"]).to eq("MyAwesomeBot/1.2.3.4 (by User1234)")
        expect(ve["note"]).to eq("Contact [EMAIL PROTECTED] [IP PROTECTED]")
        expect(ve["nested"]["inner"]).to eq("[EMAIL PROTECTED] [IP PROTECTED]")
      end
    end
  end

  # ---------------------------------------------------------------------------
  # #as_json
  # ---------------------------------------------------------------------------

  describe "#as_json" do
    let(:raw_message) { "Error from 1.2.3.4 and admin@example.com" }
    let(:raw_extra) { { "nested" => { "inner" => "admin@example.com 4.3.2.1" } } }

    it "returns the raw message and extra params for admins" do
      json = make_log(message: raw_message, extra_params: raw_extra).as_json
      expect(json["message"]).to eq(raw_message)
      expect(json["extra_params"]).to eq(raw_extra)
      expect(json).not_to have_key("ip_addr")
    end

    it "handles a nil extra_params" do
      log = make_log
      log.update_column(:extra_params, nil)
      expect(log.reload.as_json["extra_params"]).to be_nil
    end

    context "when not admin" do
      include_context "as member"

      it "scrubs IPs and emails from the message and extra params" do
        json = make_log(message: raw_message, extra_params: raw_extra).as_json
        expect(json["message"]).to eq("Error from [IP PROTECTED] and [EMAIL PROTECTED]")
        expect(json["extra_params"]["nested"]["inner"]).to eq("[EMAIL PROTECTED] [IP PROTECTED]")
        expect(json).not_to have_key("ip_addr")
      end
    end
  end

  # ---------------------------------------------------------------------------
  # #report_markdown
  # ---------------------------------------------------------------------------

  describe "#report_markdown" do
    let(:app_trace) { Rails.root.join("app/models/post.rb:10:in `save'").to_s }
    let(:gem_trace) { "#{Gem.loaded_specs['activerecord'].full_gem_path}/lib/active_record/base.rb:5:in `x'" }

    it "scrubs IPs and emails from the message and extra params even for admins" do
      log = make_log(
        message: "Error from 1.2.3.4 and admin@example.com",
        extra_params: { "referrer" => "http://5.6.7.8/?e=a@b.com", "sql" => { "binds" => ["c@d.com"] } },
      )
      report = log.report_markdown

      expect(report).to include("Error from [IP PROTECTED] and [EMAIL PROTECTED]")
      expect(report).not_to include("1.2.3.4", "admin@example.com", "5.6.7.8", "a@b.com", "c@d.com")
    end

    it "never includes the request IP address" do
      log = make_log(ip_addr: "9.8.7.6")
      expect(log.report_markdown).not_to include("9.8.7.6")
    end

    it "includes the code, commit, host and user" do
      user = create(:user)
      log = make_log(user_id: user.id, version: "deadbeef", extra_params: { "host" => "app05" })
      report = log.report_markdown

      expect(report).to include("## RuntimeError", log.code, "Commit: deadbeef", "Host: app05")
      expect(report).to include("User: #{user.name} (##{user.id}, Member)")
    end

    it "labels anonymous users and survives nil extra params" do
      log = make_log(user_id: nil)
      log.update_column(:extra_params, nil)
      expect(log.reload.report_markdown).to include("User: anonymous")
    end

    it "omits the raw backtrace when the error originates in app code" do
      log = make_log(trace: [app_trace, gem_trace].join("\n"))
      report = log.report_markdown

      expect(report).to include("app/models/post.rb:10")
      expect(report).not_to include("Raw backtrace", "active_record/base.rb")
    end

    it "adds the top raw frames when the error originates in a gem" do
      log = make_log(trace: [gem_trace, app_trace].join("\n"))
      expect(log.report_markdown).to include("Raw backtrace", "active_record/base.rb")
    end

    it "uses a fence longer than any backtick run in the message" do
      log = make_log(message: "bad ```input```")
      expect(log.report_markdown).to include("````\nbad ```input```\n````")
    end
  end
end
