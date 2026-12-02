# frozen_string_literal: true

# A cached e621 Wrapped (year-in-review) payload. See Wrapped::ReportBuilder.
#
# Final reports (built after the Wrapped year ended) are generated once and frozen; they are
# only rebuilt when the payload schema changes. Previews of a running year (early access)
# are rebuilt once they are older than PREVIEW_TTL.
class WrappedReport < ApplicationRecord
  PREVIEW_TTL = 1.hour
  FIRST_YEAR = 2007

  belongs_to :user

  # Uniqueness of (user_id, year) is enforced by the index; the controller relies on create_or_find_by!.
  validates :year, presence: true
  validates :status, inclusion: { in: %w[pending ready failed] }

  def self.valid_year?(year, now: Time.current)
    year.between?(FIRST_YEAR, now.utc.year)
  end

  def self.period_ended?(year, now: Time.current)
    now >= Wrapped::ReportBuilder.period_for(year).last
  end

  def self.available?(year, now: Time.current)
    period_ended?(year, now: now) || Danbooru.config.wrapped_early_access?
  end

  def self.available_at(year)
    Wrapped::ReportBuilder.period_for(year).last
  end

  def ready?
    status == "ready"
  end

  def pending?
    status == "pending"
  end

  def failed?
    status == "failed"
  end

  # Whether the stored payload can be served as-is.
  def fresh?(now: Time.current)
    return false unless ready? && schema_version == Wrapped::ReportBuilder::SCHEMA_VERSION
    return true if final?
    # A preview that was built before the year ended must be replaced by the final report.
    return false if self.class.period_ended?(year, now: now)

    generated_at.present? && generated_at > now - PREVIEW_TTL
  end

  def generate!(now: Time.current)
    data = Wrapped::ReportBuilder.new(user, year, now: now).build
    update!(
      status: "ready",
      data: data,
      final: data[:final],
      schema_version: Wrapped::ReportBuilder::SCHEMA_VERSION,
      generated_at: now,
    )
  rescue StandardError
    update_columns(status: "failed", updated_at: Time.current)
    raise
  end
end
