# frozen_string_literal: true

require "rails_helper"

RSpec.describe PostTagVandalismCheckJob do
  include_context "as admin"

  let(:member) { create(:user) }

  def tags(prefix, count)
    (1..count).map { |i| "#{prefix}_#{i}" }.join(" ")
  end

  # Factory posts are 640x480 jpgs, so no automatic tags skew the counts.
  def edit_as(user, tag_string:, new_tag_string:)
    post = create(:post, tag_string: tag_string)
    CurrentUser.scoped(user) { post.update!(tag_string: new_tag_string) }
    post.versions.last
  end

  def perform_for(version)
    described_class.new.perform(version.id)
  end

  def vandalize(user = member)
    perform_for(edit_as(user, tag_string: tags("vtag", 20), new_tag_string: tags("vtag", 2)))
  end

  describe "triggering edits" do
    it "creates a user ticket when more than 75% of the tags are removed" do
      version = edit_as(member, tag_string: tags("ratio", 20), new_tag_string: tags("ratio", 4))

      expect { perform_for(version) }.to change(Ticket, :count).by(1)
      ticket = Ticket.last
      expect(ticket).to have_attributes(
        qtype: "user",
        disp_id: member.id,
        accused_id: member.id,
        creator_id: User.system.id,
        status: "pending",
      )
      expect(ticket.reason).to start_with(described_class::REASON_PREFIX)
      expect(ticket.reason).to include("post ##{version.post_id}", "removed 16 of 20 tags (80%), leaving 4")
    end

    it "creates a ticket when fewer than 5 tags are left" do
      version = edit_as(member, tag_string: tags("few", 6), new_tag_string: tags("few", 4))
      expect { perform_for(version) }.to change(Ticket, :count).by(1)
    end
  end

  describe "non-triggering edits" do
    it "ignores exactly 75% removed with 5 tags left" do
      version = edit_as(member, tag_string: tags("exact", 20), new_tag_string: tags("exact", 5))
      expect { perform_for(version) }.not_to change(Ticket, :count)
    end

    it "ignores posts that already had fewer than 5 tags" do
      version = edit_as(member, tag_string: tags("sparse", 4), new_tag_string: tags("sparse", 1))
      expect { perform_for(version) }.not_to change(Ticket, :count)
    end

    it "ignores edits that only add tags" do
      version = edit_as(member, tag_string: tags("add", 2), new_tag_string: tags("add", 3))
      expect { perform_for(version) }.not_to change(Ticket, :count)
    end

    it "ignores edits by janitors" do
      expect { vandalize(create(:janitor_user)) }.not_to change(Ticket, :count)
    end

    it "does nothing when the version no longer exists" do
      expect { described_class.new.perform(0) }.not_to raise_error
    end
  end

  describe "duplicate prevention" do
    it "does not open a second ticket while one is active" do
      vandalize
      expect { vandalize }.not_to change(Ticket, :count)
    end

    it "opens a new ticket once the previous one is handled" do
      vandalize
      Ticket.last.update_columns(status: "approved")
      expect { vandalize }.to change(Ticket, :count).by(1)
    end

    it "is not blocked by an unrelated user ticket" do
      create(:ticket, accused_user: member)
      expect { vandalize }.to change(Ticket, :count).by(1)
    end
  end
end
