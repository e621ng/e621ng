# frozen_string_literal: true

require "rails_helper"

# comment_count in every post blueprint goes through Post#visible_comment_count.
RSpec.describe Post, "#visible_comment_count" do
  let(:post) { create(:post) }

  before do
    CurrentUser.scoped(create(:user)) do
      create(:comment, post: post)
      create(:hidden_comment, post: post)
    end
    post.reload
  end

  def counts
    {
      post: PostBlueprint.render_as_hash(post).dig(:stats, :comment_count),
      legacy: PostLegacyBlueprint.render_as_hash(post)[:comment_count],
      thumbnail: PostThumbnailBlueprint.render_as_hash(post)[:comment_count],
    }
  end

  it "excludes hidden comments for members" do
    CurrentUser.scoped(create(:user)) do
      expect(counts.values).to all(eq(1))
    end
  end

  it "includes hidden comments for staff" do
    CurrentUser.scoped(create(:janitor_user)) do
      expect(counts.values).to all(eq(2))
    end
  end
end
