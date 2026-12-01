# frozen_string_literal: true

require "rails_helper"

RSpec.describe WikiPagesHelper do
  include_context "as admin"

  def render_wiki(body, **)
    Nokogiri::HTML.fragment(helper.format_wiki_text(body, **).to_s)
  end

  let!(:chart) { create(:wiki_page, title: "size_chart", body: "h2. Examples\n\nChart content") }

  describe "#format_wiki_text" do
    it "wraps the output like format_text" do
      expect(render_wiki("hello").at_css("div.styled-dtext p").text).to eq("hello")
    end

    it "expands an include on its own line" do
      doc = render_wiki("Intro\n\n[include=size_chart]\n\nOutro")
      include = doc.at_css(".dtext-include[data-include='size_chart']")
      expect(include).to be_present
      expect(include.text).to include("Chart content")
      expect(include.at_css(".dtext-include-source a")["href"]).to eq("/wiki_pages/#{chart.id}")
      expect(doc.text).not_to include("[include=")
    end

    it "expands an include wrapped in a section" do
      doc = render_wiki("[section=Examples]\n[include=size_chart]\n[/section]")
      expect(doc.at_css("details .dtext-include").text).to include("Chart content")
    end

    it "normalizes the title" do
      expect(render_wiki("[include=Size Chart]").at_css(".dtext-include").text).to include("Chart content")
    end

    it "does not expand includes in code blocks" do
      doc = render_wiki("[code]\n[include=size_chart]\n[/code]")
      expect(doc.at_css(".dtext-include")).to be_nil
      expect(doc.at_css("pre").text).to include("[include=size_chart]")
    end

    it "does not expand inline includes" do
      doc = render_wiki("See [include=size_chart] here")
      expect(doc.at_css(".dtext-include")).to be_nil
    end

    it "renders a placeholder for a missing page" do
      doc = render_wiki("[include=no_such_page]")
      missing = doc.at_css(".dtext-include-missing")
      expect(missing.text).to include("Missing wiki page")
      expect(missing.at_css("a")["href"]).to include("show_or_new")
    end

    it "renders a placeholder for a deleted page" do
      create(:deleted_wiki_page, title: "gone_chart", body: "Secret")
      doc = render_wiki("[include=gone_chart]")
      expect(doc.at_css(".dtext-include-missing")).to be_present
      expect(doc.text).not_to include("Secret")
    end

    it "does not follow redirects" do
      create(:wiki_page, title: "redirect_chart", body: "Redirect body", parent: "size_chart")
      expect(render_wiki("[include=redirect_chart]").at_css(".dtext-include-missing")).to be_present
    end

    it "only expands one level deep" do
      create(:wiki_page, title: "outer_chart", body: "Outer\n\n[include=size_chart]")
      doc = render_wiki("[include=outer_chart]")
      outer = doc.at_css(".dtext-include[data-include='outer_chart']")
      expect(outer.text).to include("Outer")
      expect(outer.at_css(".dtext-include-link").text).to include("size chart")
      expect(doc.text).not_to include("Chart content")
    end

    it "does not include the page into itself" do
      doc = render_wiki("[include=size_chart]", title: "size_chart")
      expect(doc.at_css(".dtext-include-link")).to be_present
      expect(doc.text).not_to include("Chart content")
    end

    it "renders links instead when expansion is disabled" do
      doc = render_wiki("[include=size_chart]", expand_includes: false)
      expect(doc.at_css(".dtext-include-link")).to be_present
      expect(doc.text).not_to include("Chart content")
    end

    it "caps the number of included pages" do
      titles = (1..(WikiPagesHelper::MAX_WIKI_INCLUDES + 1)).map { |n| create(:wiki_page, title: "chart_#{n}", body: "Body #{n}").title }
      doc = render_wiki(titles.map { |t| "[include=#{t}]" }.join("\n\n"))
      expect(doc.css(".dtext-include[data-include]").size).to eq(WikiPagesHelper::MAX_WIKI_INCLUDES)
      expect(doc.css(".dtext-include-link").size).to eq(1)
    end

    it "loads all included pages in one query" do
      create(:wiki_page, title: "other_chart", body: "Other")
      allow(WikiPage).to receive(:where).and_call_original
      render_wiki("[include=size_chart]\n\n[include=other_chart]")
      expect(WikiPage).to have_received(:where).once
    end

    it "does not query when there are no includes" do
      allow(WikiPage).to receive(:where).and_call_original
      render_wiki("plain body")
      expect(WikiPage).not_to have_received(:where)
    end

    it "escapes the included title" do
      doc = render_wiki("[include=<script>alert(1)</script>]")
      expect(doc.at_css("script")).to be_nil
    end

    it "shares the thumbnail budget with included pages" do
      create(:wiki_page, title: "thumb_chart", body: "thumb #2\n\nthumb #3")
      html = helper.format_wiki_text("thumb #1\n\n[include=thumb_chart]", max_thumbs: 2).to_s
      expect(html.scan("thumb-placeholder-link").size).to eq(2)
    end
  end
end
