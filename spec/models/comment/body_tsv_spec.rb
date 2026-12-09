# frozen_string_literal: true

require "rails_helper"

RSpec.describe Comment do
  include_context "as admin"

  def body_tsv(comment)
    Comment.where(id: comment.id).pick(Arel.sql("body_tsv::text"))
  end

  describe "body_tsv trigger" do
    it "populates body_tsv on insert" do
      comment = create(:comment, body: "foxes running")
      expect(body_tsv(comment)).to eq("'fox':1 'run':2")
    end

    it "updates body_tsv when the body changes" do
      comment = create(:comment, body: "foxes running")
      comment.update!(body: "wolves howling")
      expect(body_tsv(comment)).to eq("'howl':2 'wolv':1")
    end

    it "leaves body_tsv alone when other columns change" do
      comment = create(:comment, body: "foxes running")
      Comment.where(id: comment.id).update_all("body_tsv = 'sentinel'::tsvector")
      comment.update_columns(score: 5)
      expect(body_tsv(comment)).to eq("'sentinel'")
    end
  end

  it "does not load body_tsv as an attribute" do
    comment = create(:comment)
    expect(Comment.find(comment.id).has_attribute?(:body_tsv)).to be(false)
  end
end
