# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/fixes/152_backfill_public_comment_count")

RSpec.describe Fixes::BackfillPublicCommentCount do
  include_context "as admin"

  def indexed_count(post)
    Post.document_store.client.get(index: Post.document_store.index_name, id: post.id)["_source"]["comment_count"]
  end

  it "fills NULL rows with the non-hidden count and reindexes posts with hidden comments", :aggregate_failures do
    mixed = create(:post)
    create(:comment, post: mixed)
    create(:hidden_comment, post: mixed)
    empty = create(:post)
    # State straight after the migration: unbackfilled rows, index holding the full count.
    Post.where(id: [mixed.id, empty.id]).update_all(public_comment_count: nil)
    mixed.reload.update_index
    expect(indexed_count(mixed)).to eq(2)

    described_class.run

    expect(mixed.reload[:public_comment_count]).to eq(1)
    expect(empty.reload[:public_comment_count]).to eq(0)
    expect(indexed_count(mixed)).to eq(1)
  end

  it "leaves rows that are already filled alone" do
    post = create(:post)
    create(:comment, post: post)
    post.update_columns(public_comment_count: 7)

    described_class.run

    expect(post.reload[:public_comment_count]).to eq(7)
  end
end
