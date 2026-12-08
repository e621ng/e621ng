# frozen_string_literal: true

require "rails_helper"

RSpec.describe SeoHelper do
  let(:primary_host) { Danbooru.config.primary_value(:hostname) }

  def records(page, mode = :numbered)
    double(pagination_mode: mode, current_page: page)
  end

  describe "#canonical_url_for" do
    it "uses the primary host" do
      expect(helper.canonical_url_for("/forums")).to eq("https://#{primary_host}/forums")
    end

    context "with an e926 profile" do
      include_context "with e926 site profile"

      it "still uses the primary host" do
        url = CurrentSite.with("e926") { helper.canonical_url_for("/forums") }
        expect(url).to eq("https://#{primary_host}/forums")
        expect(primary_host).not_to eq("e926.net")
      end
    end
  end

  describe "#paginated_canonical_url" do
    it "leaves the page off the first page" do
      expect(helper.paginated_canonical_url("/forums/1", records(1))).to eq("https://#{primary_host}/forums/1")
    end

    it "keeps numbered pages" do
      expect(helper.paginated_canonical_url("/forums/1", records(3))).to eq("https://#{primary_host}/forums/1?page=3")
    end

    it "is nil for sequential pages" do
      expect(helper.paginated_canonical_url("/forums/1", records(nil, :sequential_before))).to be_nil
    end
  end

  describe "#seo_page_suffix" do
    it { expect(helper.seo_page_suffix(records(1))).to eq("") }
    it { expect(helper.seo_page_suffix(records(2))).to eq(" - Page 2") }
    it { expect(helper.seo_page_suffix(records(nil, :sequential_after))).to eq("") }
  end

  describe "#breadcrumb_json_ld" do
    def parse(html)
      node = Nokogiri::HTML5.fragment(html).at_css('script[type="application/ld+json"]')
      JSON.parse(node.text)
    end

    it "numbers the items and drops missing urls" do
      data = parse(helper.breadcrumb_json_ld([["Forum", "https://x/forums"], ["Topic", nil]]))
      expect(data["@type"]).to eq("BreadcrumbList")
      expect(data["itemListElement"]).to eq([
        { "@type" => "ListItem", "position" => 1, "name" => "Forum", "item" => "https://x/forums" },
        { "@type" => "ListItem", "position" => 2, "name" => "Topic" },
      ])
    end

    it "can't be closed by a name" do
      html = helper.breadcrumb_json_ld([["</script><script>alert(1)</script>", nil]])
      expect(html.scan("</script>").size).to eq(1)
      expect(parse(html)["itemListElement"][0]["name"]).to eq("</script><script>alert(1)</script>")
    end
  end
end
