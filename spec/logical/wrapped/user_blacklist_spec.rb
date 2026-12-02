# frozen_string_literal: true

require "rails_helper"

RSpec.describe Wrapped::UserBlacklist do
  def match?(blacklist, tags, rating = "s")
    described_class.new(blacklist).match?(tags.split, rating)
  end

  it "matches when every plain tag of a line is present" do
    expect(match?("a b", "a b c")).to be true
    expect(match?("a b", "a c")).to be false
  end

  it "honours negated tags" do
    expect(match?("a -b", "a")).to be true
    expect(match?("a -b", "a b")).to be false
  end

  it "honours ratings" do
    expect(match?("rating:e", "a", "e")).to be true
    expect(match?("rating:explicit", "a", "s")).to be false
    expect(match?("a -rating:s", "a", "q")).to be true
  end

  it "treats ~tags as any-of" do
    expect(match?("~a ~b", "b")).to be true
    expect(match?("~a ~b", "c")).to be false
  end

  it "ignores comments, blank lines and unsupported metatags" do
    expect(match?("# a\n\nscore:<0\nfav:someone", "a")).to be false
    expect(match?("a* ", "abc")).to be false
  end
end
