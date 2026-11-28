# frozen_string_literal: true

require "rails_helper"

RSpec.describe PostReportReason do
  include_context "as admin"

  describe "validations" do
    it "is unique" do
      create(:post_report_reason, reason: "Inappropriate content")
      duplicate = build(:post_report_reason, reason: "Inappropriate content")

      expect(duplicate).not_to be_valid
      expect(duplicate.errors[:reason]).to include("has already been taken")
    end
  end

  describe "class methods" do
    describe ".for_radio" do
      it "returns reasons in descending order of ID" do
        # Seeded reason - always expected to be there.
        reason0 = PostReportReason.find_by(reason: "Malicious File")

        reason1 = create(:post_report_reason, reason: "Reason 1")
        reason2 = create(:post_report_reason, reason: "Reason 2")
        reason3 = create(:post_report_reason, reason: "Reason 3")

        expect(PostReportReason.for_radio).to eq([reason3, reason2, reason1, reason0])
      end
    end

    describe "cache invalidation" do
      before do
        allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
      end

      it "invalidates the cache after create" do
        PostReportReason.for_radio # warm cache
        reason = create(:post_report_reason)
        expect(PostReportReason.for_radio).to include(reason)
      end

      it "invalidates the cache after save" do
        reason = create(:post_report_reason, description: "original text")
        PostReportReason.for_radio # warm cache
        reason.update!(description: "updated text")
        expect(PostReportReason.for_radio.find { |r| r.id == reason.id }.description).to eq("updated text")
      end

      it "invalidates the cache after destroy" do
        reason = create(:post_report_reason)
        PostReportReason.for_radio # warm cache
        reason.destroy!
        expect(PostReportReason.for_radio).not_to include(reason)
      end
    end
  end
end
