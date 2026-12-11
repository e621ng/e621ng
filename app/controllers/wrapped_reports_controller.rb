# frozen_string_literal: true

# JSON endpoint for the external e621 Wrapped app. Always reports on the current user; there is
# deliberately no way to ask for someone else's report. Reachable with a `wrapped`-scoped OAuth
# token (as well as `full` tokens and normal logins).
class WrappedReportsController < ApplicationController
  RETRY_AFTER = 3
  FAILED_COOLDOWN = 10.minutes

  allow_oauth_scopes :wrapped, only: %i[show]

  def show
    response.headers["Cache-Control"] = "private, no-store"
    return render_status(401, "unauthorized") if CurrentUser.user.is_logged_out?

    year = Integer(params[:year], 10, exception: false)
    return render_status(422, "invalid_year") if year.nil? || !WrappedReport.valid_year?(year)
    unless WrappedReport.available?(year)
      return render_status(404, "not_available", available_at: WrappedReport.available_at(year).utc.iso8601)
    end

    # Look up first: create_or_find_by! alone fails an INSERT on every poll, which APM reports as an error.
    report = WrappedReport.find_by(user_id: CurrentUser.id, year: year) ||
             WrappedReport.create_or_find_by!(user_id: CurrentUser.id, year: year)
    return render(json: report.data, status: 200) if report.fresh?

    # Polling must not rerun an expensive failed build back to back.
    if report.failed? && report.updated_at > FAILED_COOLDOWN.ago
      retry_after = (report.updated_at + FAILED_COOLDOWN - Time.current).ceil
      response.headers["Retry-After"] = retry_after.to_s
      return render_status(500, "failed", retry_after: retry_after)
    end

    report.update_columns(status: "pending", updated_at: Time.current) unless report.pending?
    WrappedReportJob.perform_async(CurrentUser.id, year)

    response.headers["Retry-After"] = RETRY_AFTER.to_s
    render_status(202, "pending", retry_after: RETRY_AFTER)
  end

  private

  def render_status(status, name, **extra)
    render json: { status: name, **extra }, status: status
  end
end
