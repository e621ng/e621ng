# frozen_string_literal: true

require "rails_helper"

RSpec.describe WrappedReportJob do
  let(:user) { create(:user) }

  it "builds a pending report" do
    report = WrappedReport.create!(user: user, year: 2025)
    travel_to(Time.utc(2026, 1, 10)) { described_class.new.perform(user.id, 2025) }
    report.reload
    expect(report).to be_ready
    expect(report.final).to be true
    expect(report.schema_version).to eq(Wrapped::ReportBuilder::SCHEMA_VERSION)
    expect(report.data["year"]).to eq(2025)
  end

  it "does not rebuild a fresh report" do
    report = WrappedReport.create!(user: user, year: 2025, status: "ready", final: true, data: { "x" => 1 },
                                   schema_version: Wrapped::ReportBuilder::SCHEMA_VERSION, generated_at: Time.utc(2026, 1, 1))
    travel_to(Time.utc(2026, 6, 1)) { described_class.new.perform(user.id, 2025) }
    expect(report.reload.data).to eq("x" => 1)
  end

  # Raising would leave the until_executed lock in place for its whole TTL.
  it "marks the report failed and logs instead of raising when building fails" do
    report = WrappedReport.create!(user: user, year: 2025)
    allow(Wrapped::ReportBuilder).to receive(:new).and_raise(StandardError, "boom")
    allow(DanbooruLogger).to receive(:log)
    expect { described_class.new.perform(user.id, 2025) }.not_to raise_error
    expect(DanbooruLogger).to have_received(:log).with(an_instance_of(StandardError))
    expect(report.reload).to be_failed
  end
end
