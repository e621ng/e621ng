# frozen_string_literal: true

require "rails_helper"

# --------------------------------------------------------------------------- #
#                       PostSet Maintainer Dmails                             #
# --------------------------------------------------------------------------- #

RSpec.describe PostSet do
  include_context "as member"

  let(:owner)       { CurrentUser.user }
  let(:set)         { create(:public_post_set, creator: owner) }
  let!(:maintainer) { create(:approved_post_set_maintainer, post_set: set) }

  def dmails_to_maintainer(title)
    Dmail.where(to_id: maintainer.user_id, title: title)
  end

  it "dmails maintainers when the set is made private" do
    expect { set.update!(is_public: false) }
      .to change { dmails_to_maintainer("A set you maintain was made private").count }.by(1)
  end

  it "removes pending invites when the set is made private" do
    pending_invite = create(:post_set_maintainer, post_set: set)

    set.update!(is_public: false)

    expect(PostSetMaintainer.exists?(pending_invite.id)).to be(false)
  end

  it "dmails maintainers when the set is made public again" do
    set.update!(is_public: false)

    # visibility dmails are limited to one per set per day
    travel(25.hours) do
      expect { set.update!(is_public: true) }
        .to change { dmails_to_maintainer("A private set you had maintained was made public again").count }.by(1)
    end
  end

  it "dmails maintainers when the set is deleted" do
    expect { set.destroy! }
      .to change { dmails_to_maintainer("A set you maintain was deleted").count }.by(1)
  end

  it "does not dmail maintainers when visibility is unchanged" do
    expect { set.update!(description: "changed") }
      .not_to(change { Dmail.where(to_id: maintainer.user_id).count })
  end
end
