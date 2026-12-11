# frozen_string_literal: true

require "rails_helper"

RSpec.describe WrappedReportsController do
  let(:user) { create(:user) }
  # After the 2025 Wrapped year ended, before the 2026 one did.
  let(:now) { Time.utc(2026, 3, 1, 12) }

  before do
    travel_to(now)
    allow(Danbooru.config.custom_configuration).to receive(:wrapped_early_access?).and_return(false)
  end

  def get_report(year, headers: {})
    get wrapped_report_path(year: year), headers: { "Accept" => "application/json" }.merge(headers)
  end

  describe "statuses" do
    before { sign_in_as(user) }

    it "enqueues the report and returns 202 when there is none" do
      get_report(2025)
      expect(response).to have_http_status(:accepted)
      expect(response.headers["Retry-After"]).to eq("3")
      expect(response.parsed_body).to eq("status" => "pending", "retry_after" => 3)
      expect(WrappedReportJob).to have_enqueued_sidekiq_job(user.id, 2025)
      expect(WrappedReport.find_by(user_id: user.id, year: 2025)).to be_pending
    end

    it "returns the stored payload when the report is ready" do
      WrappedReport.create!(user: user, year: 2025, status: "ready", final: true, data: { "year" => 2025 },
                            schema_version: Wrapped::ReportBuilder::SCHEMA_VERSION, generated_at: 1.day.ago)
      get_report(2025)
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq("year" => 2025)
      expect(WrappedReportJob).not_to have_enqueued_sidekiq_job(user.id, 2025)
    end

    it "does not attempt an insert when the report already exists" do
      WrappedReport.create!(user: user, year: 2025, status: "pending")
      allow(WrappedReport).to receive(:create_or_find_by!).and_call_original
      get_report(2025)
      expect(WrappedReport).not_to have_received(:create_or_find_by!)
      expect(response).to have_http_status(:accepted)
      expect(WrappedReport.where(user_id: user.id, year: 2025).count).to eq(1)
    end

    it "never regenerates a final report" do
      WrappedReport.create!(user: user, year: 2025, status: "ready", final: true, data: { "year" => 2025 },
                            schema_version: Wrapped::ReportBuilder::SCHEMA_VERSION, generated_at: 60.days.ago)
      get_report(2025)
      expect(response).to have_http_status(:ok)
    end

    it "rebuilds a report with an outdated schema" do
      WrappedReport.create!(user: user, year: 2025, status: "ready", final: true, data: {}, schema_version: 0, generated_at: 1.day.ago)
      get_report(2025)
      expect(response).to have_http_status(:accepted)
    end

    it "returns 500 without re-enqueueing while a failure is cooling down" do
      report = WrappedReport.create!(user: user, year: 2025, status: "failed")
      report.update_columns(updated_at: 4.minutes.ago)
      get_report(2025)
      expect(response).to have_http_status(:internal_server_error)
      expect(response.headers["Retry-After"]).to eq("360")
      expect(response.parsed_body).to eq("status" => "failed", "retry_after" => 360)
      expect(WrappedReportJob).not_to have_enqueued_sidekiq_job(user.id, 2025)
      expect(report.reload).to be_failed
    end

    it "re-enqueues a failed report once the cooldown has passed" do
      report = WrappedReport.create!(user: user, year: 2025, status: "failed")
      report.update_columns(updated_at: 11.minutes.ago)
      get_report(2025)
      expect(response).to have_http_status(:accepted)
      expect(WrappedReportJob).to have_enqueued_sidekiq_job(user.id, 2025)
      expect(report.reload).to be_pending
    end

    it "returns 404 for a year that has not ended" do
      boundary = Danbooru.config.wrapped_period_boundary
      get_report(2026)
      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body).to eq("status" => "not_available", "available_at" => Time.utc(2026, boundary[:month], boundary[:day]).iso8601)
    end

    it "allows a running year with early access" do
      allow(Danbooru.config.custom_configuration).to receive(:wrapped_early_access?).and_return(true)
      get_report(2026)
      expect(response).to have_http_status(:accepted)
    end

    it "returns 422 for years out of range" do
      get_report(2006)
      expect(response).to have_http_status(:unprocessable_content)
      get_report(2027)
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body).to eq("status" => "invalid_year")
    end

    it "ignores any attempt to name another user" do
      other = create(:user)
      get wrapped_report_path(year: 2025, user_id: other.id), headers: { "Accept" => "application/json" }
      expect(WrappedReport.where(user_id: other.id)).to be_empty
      expect(WrappedReport.where(user_id: user.id)).to exist
    end
  end

  it "returns 401 when logged out" do
    get_report(2025)
    expect(response).to have_http_status(:unauthorized)
  end

  describe "OAuth scopes" do
    # Only staff-owned applications may carry the `wrapped` scope.
    let(:oauth_app) do
      Doorkeeper::Application.create!(name: "wrapped", redirect_uri: "http://localhost/cb", scopes: "openid profile wrapped full",
                                      confidential: true, owner: create(:staff_user))
    end

    def bearer(scopes)
      token = Doorkeeper::AccessToken.create!(application: oauth_app, resource_owner_id: user.id, scopes: scopes)
      { "Authorization" => "Bearer #{token.token}" }
    end

    it "accepts a `wrapped` token" do
      get_report(2025, headers: bearer("openid profile wrapped"))
      expect(response).to have_http_status(:accepted)
      expect(WrappedReport.find_by(user_id: user.id, year: 2025)).to be_present
    end

    it "accepts a `full` token" do
      get_report(2025, headers: bearer("openid full"))
      expect(response).to have_http_status(:accepted)
    end

    it "rejects an identity-only token" do
      get_report(2025, headers: bearer("openid profile"))
      expect(response).to have_http_status(:unauthorized)
      expect(response.headers["WWW-Authenticate"]).to eq(%(Bearer error="insufficient_scope", scope="wrapped"))
    end

    it "does not let a `wrapped` token reach other endpoints" do
      headers = bearer("openid wrapped")
      [posts_path(format: :json), favorites_path(format: :json), user_path(user, format: :json)].each do |path|
        get path, headers: headers
        expect(response).to have_http_status(:unauthorized), "expected 401 from #{path}, got #{response.status}"
        expect(response.headers["WWW-Authenticate"]).to include(%(scope="full"))
      end
    end

    it "does not let a `wrapped` token write" do
      post_record = CurrentUser.scoped(create(:user)) { create(:post) }
      post favorites_path(format: :json), params: { post_id: post_record.id }, headers: bearer("openid wrapped")
      expect(response).to have_http_status(:unauthorized)
      expect(Favorite.where(user_id: user.id)).to be_empty
    end
  end
end
