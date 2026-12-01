# frozen_string_literal: true

require "rails_helper"

RSpec.describe PostFlag do
  include_context "as admin"

  # -------------------------------------------------------------------------
  # before_save :update_post
  # -------------------------------------------------------------------------
  describe "#update_post (before_save)" do
    it "sets post.is_flagged to true when a flag is created" do
      post = create(:post, is_flagged: false)
      create(:post_flag, post: post)
      expect(post.reload.is_flagged).to be true
    end
  end

  # -------------------------------------------------------------------------
  # after_create :create_post_event
  # -------------------------------------------------------------------------
  describe "#create_post_event (after_create)" do
    it "creates a PostEvent with action flag_created for a regular flag" do
      expect { create(:post_flag) }.to change(PostEvent, :count).by(1)
      expect(PostEvent.last.action).to eq("flag_created")
    end

    it "records the flag reason in the PostEvent extra_data" do
      flag = create(:post_flag)
      event = PostEvent.where(post_id: flag.post_id).last
      expect(event.extra_data["reason"]).to be_present
    end

    it "attributes the PostEvent to the flag creator, not CurrentUser" do
      flag = create(:post_flag, creator: User.system, creator_ip_addr: "127.0.0.1")
      event = PostEvent.where(post_id: flag.post_id, action: "flag_created").last
      expect(event.creator_id).to eq(User.system.id)
      expect(event.creator_id).not_to eq(CurrentUser.id)
    end
  end

  # -------------------------------------------------------------------------
  # after_commit :index_post
  # -------------------------------------------------------------------------
  describe "#index_post (after_commit)" do
    it "calls update_index on the post after the flag is committed" do
      post = create(:post)
      allow(post).to receive(:update_index).and_call_original
      create(:post_flag, post: post)
      expect(post).to have_received(:update_index).at_least(:once)
    end
  end
end
