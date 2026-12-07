# frozen_string_literal: true

require "rails_helper"

# --------------------------------------------------------------------------- #
#                        Takedown StatusMethods                               #
# --------------------------------------------------------------------------- #

RSpec.describe Takedown do
  subject(:takedown) { create(:takedown) }

  include_context "as admin"

  # -------------------------------------------------------------------------
  # completed?
  # -------------------------------------------------------------------------
  describe "#completed?" do
    %w[approved denied partial].each do |completed_status|
      it "returns true when status is '#{completed_status}'" do
        takedown.update_columns(status: completed_status)
        expect(takedown.completed?).to be true
      end
    end

    it "returns false when status is 'pending'" do
      takedown.update_columns(status: "pending")
      expect(takedown.completed?).to be false
    end

    it "returns false when status is 'inactive'" do
      takedown.update_columns(status: "inactive")
      expect(takedown.completed?).to be false
    end
  end

  # -------------------------------------------------------------------------
  # status validation
  # -------------------------------------------------------------------------
  describe "status" do
    it "rejects unknown statuses" do
      takedown.status = "bogus"
      expect(takedown).not_to be_valid
      expect(takedown.errors[:status]).to be_present
    end

    it "accepts inactive" do
      takedown.status = "inactive"
      expect(takedown).to be_valid
    end
  end

  # -------------------------------------------------------------------------
  # .deactivate_stale!
  # -------------------------------------------------------------------------
  describe ".deactivate_stale!" do
    let(:cutoff) { Danbooru.config.takedown_inactive_after }

    it "marks pending takedowns untouched past the cutoff as inactive" do
      stale = create(:takedown).tap { |t| t.update_columns(updated_at: (cutoff + 1.day).ago) }

      expect(described_class.deactivate_stale!).to eq(1)
      expect(stale.reload.status).to eq("inactive")
      expect(stale.updated_at).to be > 1.minute.ago
    end

    it "leaves recently updated pending takedowns alone" do
      fresh = create(:takedown).tap { |t| t.update_columns(updated_at: (cutoff - 1.day).ago) }

      described_class.deactivate_stale!
      expect(fresh.reload.status).to eq("pending")
    end

    it "leaves stale takedowns with other statuses alone" do
      denied = create(:takedown).tap { |t| t.update_columns(status: "denied", updated_at: (cutoff + 1.day).ago) }

      described_class.deactivate_stale!
      expect(denied.reload.status).to eq("denied")
    end

    it "does not touch post_ids" do
      stale = create(:takedown).tap { |t| t.update_columns(post_ids: "999999999", updated_at: (cutoff + 1.day).ago) }

      described_class.deactivate_stale!
      expect(stale.reload.post_ids).to eq("999999999")
    end

    it "uses the configured cutoff" do
      allow(Danbooru.config.custom_configuration).to receive(:takedown_inactive_after).and_return(10.days)
      stale = create(:takedown).tap { |t| t.update_columns(updated_at: 11.days.ago) }

      described_class.deactivate_stale!
      expect(stale.reload.status).to eq("inactive")
    end
  end

  # -------------------------------------------------------------------------
  # calculated_status
  # -------------------------------------------------------------------------
  describe "#calculated_status" do
    context "when all posts are marked for deletion" do
      it "returns 'approved'" do
        takedown.update_columns(post_ids: "1 2", del_post_ids: "1 2")
        takedown.clear_cached_arrays
        expect(takedown.calculated_status).to eq("approved")
      end
    end

    context "when no posts are marked for deletion" do
      it "returns 'denied'" do
        takedown.update_columns(post_ids: "1 2", del_post_ids: "")
        takedown.clear_cached_arrays
        expect(takedown.calculated_status).to eq("denied")
      end
    end

    context "when some posts are marked for deletion and some are kept" do
      it "returns 'partial'" do
        takedown.update_columns(post_ids: "1 2 3", del_post_ids: "1")
        takedown.clear_cached_arrays
        expect(takedown.calculated_status).to eq("partial")
      end
    end

    context "when post_ids is empty" do
      # FIXME: this is a potential bug — with no posts at all, kept_count == 0,
      # so the method returns 'approved' even though nothing was actually processed.
      it "returns 'approved' (both kept and deleted counts are zero)" do
        takedown.update_columns(post_ids: "", del_post_ids: "")
        takedown.clear_cached_arrays
        expect(takedown.calculated_status).to eq("approved")
      end
    end
  end
end
