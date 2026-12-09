# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/fixes/151_backfill_comment_body_tsv")

RSpec.describe Fixes::BackfillCommentBodyTsv do
  include_context "as admin"

  def body_tsv(comment)
    Comment.where(id: comment.id).pick(Arel.sql("body_tsv::text"))
  end

  # Simulates comments created before the column existed.
  def clear!(*comments)
    Comment.where(id: comments.map(&:id)).update_all(body_tsv: nil)
  end

  it "backfills comments without a body_tsv" do
    comment = create(:comment, body: "foxes running")
    clear!(comment)

    described_class.run

    expect(body_tsv(comment)).to eq("'fox':1 'run':2")
  end

  it "skips comments that already have a body_tsv" do
    comment = create(:comment, body: "foxes running")
    Comment.where(id: comment.id).update_all("body_tsv = 'sentinel'::tsvector")

    described_class.run

    expect(body_tsv(comment)).to eq("'sentinel'")
  end

  it "pages through more than one batch" do
    stub_const("#{described_class}::BATCH_SIZE", 1)
    comments = create_list(:comment, 3, body: "foxes running")
    clear!(*comments)

    described_class.run

    comments.each { |comment| expect(body_tsv(comment)).to eq("'fox':1 'run':2") }
  end
end
