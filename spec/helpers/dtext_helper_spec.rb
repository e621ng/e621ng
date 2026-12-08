# frozen_string_literal: true

require "rails_helper"

RSpec.describe DtextHelper do
  describe "#format_plaintext" do
    it "returns an empty string for nil" do
      expect(helper.format_plaintext(nil)).to eq("")
    end

    it "strips markup and decodes entities" do
      expect(helper.format_plaintext(%([b]Artist's[/b] "quoted" note & <more>))).to eq(%(Artist's "quoted" note & <more>))
    end

    it "is escaped exactly once by tag helpers" do
      meta = helper.tag.meta(content: helper.format_plaintext(%(Artist's "quoted" & <more>)))
      expect(meta).to eq(%(<meta content="Artist&#39;s &quot;quoted&quot; &amp; &lt;more&gt;">))
    end

    it "keeps punctuation next to inline markup and separates blocks" do
      expect(helper.format_plaintext("[b]bold[/b], [i]italic[/i].\n\nNext paragraph")).to eq("bold, italic. Next paragraph")
    end

    it "keeps quotes and spoilers by default" do
      expect(helper.format_plaintext("[quote]theirs[/quote] mine [spoiler]secret[/spoiler]")).to eq("theirs mine secret")
    end

    it "drops quotes and spoilers for excerpts" do
      text = "[quote]theirs[/quote]\nmine [spoiler]secret[/spoiler] & more"
      expect(helper.format_plaintext(text, excerpt: true)).to eq("mine & more")
    end
  end
end
