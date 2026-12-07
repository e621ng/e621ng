# frozen_string_literal: true

require "rails_helper"

# --------------------------------------------------------------------------- #
#                    User upload karma / upload slots                         #
# --------------------------------------------------------------------------- #

RSpec.describe User do
  include_context "as admin"

  let(:user) { create(:user) }

  def set_karma(target, value)
    target.user_status.update_columns(upload_karma: value)
    target.reload
  end

  describe "#upload_slots" do
    before do
      allow(Danbooru.config.custom_configuration).to receive(:upload_slots_base).and_return(10)
    end

    it "equals the base for a fresh user with no activity" do
      expect(user.upload_slots).to eq(10)
    end

    it "is 0 when the user has no_uploading set, regardless of the formula" do
      user.update(no_uploading: true)
      expect(user.upload_slots).to eq(0)
    end

    it "subtracts pending posts and a quarter of the deleted group" do
      create(:pending_post, uploader: user)
      user.user_status.update_columns(post_replacement_rejected_count: 8)
      user.reload
      # 10 - 1 pending - (8 / 4) = 7
      expect(user.upload_slots).to eq(7)
    end

    it "never goes negative" do
      user.user_status.update_columns(post_replacement_rejected_count: 100)
      user.reload
      expect(user.upload_slots).to eq(0)
    end

    it "counts uploads that are still being processed as pending" do
      create(:upload, uploader: user, status: "queued")
      create(:upload, uploader: user, status: "processing")
      create(:upload, uploader: user, status: "failed")
      # Validating the uploads memoized the limits on `user`; read them on a fresh instance.
      expect(User.find(user.id).upload_slots).to eq(8)
    end
  end

  describe "#upload_slots_max_unclamped" do
    before do
      allow(Danbooru.config.custom_configuration).to receive(:upload_slots_base).and_return(10)
    end

    it "reports values below 0 that #upload_slots_max clamps" do
      user.user_status.update_columns(post_replacement_rejected_count: 60)
      user.reload
      # 10 - (60 / 4) = -5
      expect(user.upload_slots_max_unclamped).to eq(-5)
      expect(user.upload_slots_max).to eq(0)
    end
  end

  describe "#base_upload_limit_for_slots" do
    before do
      allow(Danbooru.config.custom_configuration).to receive(:upload_slots_base).and_return(10)
      user.user_status.update_columns(post_replacement_rejected_count: 61)
      create_list(:post, 10, uploader: user)
      user.reload
    end

    it "returns the base that produces the target slot count" do
      # 10 - (10 / 10) + (61 / 4) = 24
      expect(user.base_upload_limit_for_slots(10)).to eq(24)
      user.update!(base_upload_limit: 24)
      expect(User.find(user.id).upload_slots_max).to eq(10)
    end

    it "clamps the target to the slot ceiling" do
      expect(user.base_upload_limit_for_slots(1_000)).to eq(user.base_upload_limit_for_slots(user.upload_slot_ceiling))
    end

    it "clamps negative targets to 0" do
      expect(user.base_upload_limit_for_slots(-5)).to eq(user.base_upload_limit_for_slots(0))
    end
  end

  describe "#hourly_upload_limit" do
    before { allow(Danbooru.config.custom_configuration).to receive(:hourly_upload_limit).and_return(5) }

    it "counts in-flight uploads alongside recent posts" do
      create(:post, uploader: user)
      create(:upload, uploader: user, status: "queued")
      create(:upload, uploader: user, status: "completed")
      expect(User.find(user.id).hourly_upload_limit).to eq(3)
    end
  end

  describe "#can_upload_with_reason" do
    before do
      allow(Danbooru.config.custom_configuration).to receive_messages(
        upload_karma_l1_threshold: 100,
        upload_karma_l10_threshold: 10_000,
        upload_karma_free_threshold: 1,
        upload_slots_base: 10,
      )
    end

    it "allows an above-threshold user to bypass the queue" do
      member = create(:user)

      # zero out the user's upload slots so that the only reason they can upload is their karma level
      member.user_status.update_columns(post_replacement_rejected_count: 100)

      set_karma(member, User.required_karma_for_level(Danbooru.config.upload_karma_free_threshold))
      expect(member.can_upload_with_reason).to be true
    end

    it "allows an approver to bypass the queue" do
      approver = create(:approver_user)
      expect(approver.can_upload_with_reason).to be true
    end

    it "returns :REJ_UPLOAD_LIMIT when a below-threshold user is out of slots" do
      member = create(:user)
      member.user_status.update_columns(post_replacement_rejected_count: 100)
      member.reload
      expect(member.can_upload_with_reason).to eq(:REJ_UPLOAD_LIMIT)
    end

    it "returns :REJ_UPLOAD_DISABLED when uploading is disabled for the user" do
      member = create(:user, no_uploading: true)
      expect(member.can_upload_with_reason).to eq(:REJ_UPLOAD_DISABLED)
    end

    it "returns :REJ_UPLOAD_DISABLED even for an approver" do
      approver = create(:approver_user, no_uploading: true)
      expect(approver.can_upload_with_reason).to eq(:REJ_UPLOAD_DISABLED)
    end

    context "when the hourly limit is used up" do
      before { allow(Danbooru.config.custom_configuration).to receive(:hourly_upload_limit).and_return(1) }

      it "returns :REJ_UPLOAD_HOURLY" do
        member = create(:user, created_at: 2.weeks.ago)
        create(:post, uploader: member)
        expect(User.find(member.id).can_upload_with_reason).to eq(:REJ_UPLOAD_HOURLY)
      end

      it "returns :REJ_UPLOAD_HOURLY even for an approver" do
        approver = create(:approver_user)
        create(:post, uploader: approver)
        expect(User.find(approver.id).can_upload_with_reason).to eq(:REJ_UPLOAD_HOURLY)
      end

      it "is ignored when throttles are disabled" do
        allow(Danbooru.config.custom_configuration).to receive(:disable_throttles?).and_return(true)
        member = create(:user, created_at: 2.weeks.ago)
        create(:post, uploader: member)
        expect(User.find(member.id).can_upload_with_reason).to be true
      end
    end

    it "returns :REJ_UPLOAD_NEWBIE for an account younger than a week" do
      member = create(:user, created_at: 6.days.ago)
      expect(member.can_upload_with_reason).to eq(:REJ_UPLOAD_NEWBIE)
    end

    it "allows an account older than a week" do
      member = create(:user, created_at: 8.days.ago)
      expect(member.can_upload_with_reason).to be true
    end

    context "when the post edit limit is used up" do
      it "returns :REJ_UPLOAD_EDIT for a member" do
        member = create(:user, created_at: 2.weeks.ago)
        allow(member).to receive(:post_edit_limit).and_return(0)
        expect(member.can_upload_with_reason).to eq(:REJ_UPLOAD_EDIT)
      end

      it "does not apply to a privileged user" do
        privileged = create(:privileged_user, created_at: 2.weeks.ago)
        allow(privileged).to receive(:post_edit_limit).and_return(0)
        expect(privileged.can_upload_with_reason).to be true
      end
    end

    it "allows a manual grantee to bypass the queue with zero slots" do
      member = create(:user, can_upload_free: true)
      member.user_status.update_columns(post_replacement_rejected_count: 100)
      member.reload
      expect(member.can_upload_with_reason).to be true
    end

    it "allows a manual grantee when the karma threshold is nil" do
      allow(Danbooru.config.custom_configuration).to receive(:upload_karma_free_threshold).and_return(nil)
      member = create(:user, can_upload_free: true)
      member.user_status.update_columns(post_replacement_rejected_count: 100)
      member.reload
      expect(member.can_upload_with_reason).to be true
    end

    it "returns :REJ_UPLOAD_LIMIT for a granted-but-banned user who is out of slots" do
      member = create(:user, can_upload_free: true, no_karma_free: true)
      member.user_status.update_columns(post_replacement_rejected_count: 100)
      member.reload
      expect(member.can_upload_with_reason).to eq(:REJ_UPLOAD_LIMIT)
    end
  end
end
