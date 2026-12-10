# frozen_string_literal: true

require "rails_helper"

RSpec.describe IndexSortHelper do
  let(:sorts) do
    {
      id: { "id_desc" => "descending", "id_asc" => "ascending" },
      name: { "name" => "ascending", "name_desc" => "descending" },
    }
  end

  def with_query(query)
    allow(helper).to receive(:request).and_return(instance_double(ActionDispatch::Request, query_parameters: query))
  end

  describe "#current_index_order" do
    it "returns a known order" do
      with_query("search" => { "order" => "name_desc" })
      expect(helper.current_index_order(sorts, default: "id_desc")).to eq("name_desc")
    end

    it "returns the default without an order" do
      with_query({})
      expect(helper.current_index_order(sorts, default: "name")).to eq("name")
    end

    it "returns the default for an unknown order" do
      with_query("search" => { "order" => "bogus" })
      expect(helper.current_index_order(sorts, default: "name")).to eq("name")
    end

    it "returns the default when search is not a hash" do
      with_query("search" => "bogus")
      expect(helper.current_index_order(sorts, default: "name")).to eq("name")
    end

    it "maps an aliased order" do
      with_query("search" => { "order" => "created_at" })
      expect(helper.current_index_order(sorts, default: "name", aliases: { "created_at" => "id_desc" })).to eq("id_desc")
    end

    it "returns nil for an order aliased to no column" do
      with_query("search" => { "order" => "similarity" })
      expect(helper.current_index_order(sorts, default: "name", aliases: { "similarity" => nil })).to be_nil
    end

    it "returns id_desc on sequential pages, which ignore the order" do
      with_query("search" => { "order" => "name" }, "page" => "b123")
      expect(helper.current_index_order(sorts, default: "name")).to eq("id_desc")
    end
  end

  describe "#index_sort_link" do
    let(:sorts_with_single) { sorts.merge(status: { "status" => "descending" }) }

    def link_order(column, current)
      order = nil
      allow(helper).to receive(:url_for).and_call_original
      allow(helper).to receive(:url_for).with(hash_including(:params)) do |options|
        order = options[:params]["search"]["order"]
        "/index"
      end
      helper.index_sort_link(sorts_with_single, column, "Label", "classes", current: current)
      order
    end

    it "applies a column's first order while another column is sorted" do
      with_query("search" => { "order" => "name" })
      expect(link_order(:id, "name")).to eq("id_desc")
    end

    it "reverses the sorted column" do
      with_query("search" => { "order" => "id_desc" })
      expect(link_order(:id, "id_desc")).to eq("id_asc")
    end

    it "keeps the order of a sorted column with a single order" do
      with_query("search" => { "order" => "status" })
      expect(link_order(:status, "status")).to eq("status")
    end

    def link(column, current)
      allow(helper).to receive(:url_for).and_return("/index")
      Nokogiri::HTML5.fragment(helper.index_sort_link(sorts_with_single, column, "Label", "classes", current: current)).at_css("a")
    end

    it "marks the sorted column with its direction" do
      with_query("search" => { "order" => "id_desc" })
      sorted = link(:id, "id_desc")
      expect(sorted["aria-current"]).to eq("true")
      expect(sorted["aria-label"]).to eq("Label, sorted descending")
      expect(sorted.at_css(".sort-mark").text).to eq("▼")
    end

    it "marks a sorted column with a single order without a direction" do
      with_query("search" => { "order" => "status" })
      sorted = link(:status, "status")
      expect(sorted["aria-current"]).to eq("true")
      expect(sorted["aria-label"]).to eq("Label, sorted")
      expect(sorted.at_css(".sort-mark").text).to be_empty
    end
  end

  describe "#index_list_header" do
    def header(sort_link)
      html = helper.index_list_header(sort_link: sort_link, label: "Sort things") do |column|
        helper.safe_join([column.call(:name, "Name", "tl-name"), helper.tag.span("Other", class: "tl-other")])
      end
      Nokogiri::HTML5.fragment(html).at_css(".index-list-header")
    end

    it "is a nav of sort links with a sort link helper" do
      helper.define_singleton_method(:thing_sort_link) { |column, label, classes| link_to(label, "/things?#{column}", class: classes) }
      nav = header(:thing_sort_link)
      expect(nav.name).to eq("nav")
      expect(nav["aria-label"]).to eq("Sort things")
      expect(nav.at_css(".index-list-sort-by").text).to eq("Sort by")
      expect(nav.at_css("a.tl-name")["href"]).to eq("/things?name")
      expect(nav.at_css("span.tl-other")).not_to be_nil
    end

    it "is a plain row of labels without one" do
      row = header(nil)
      expect(row.name).to eq("div")
      expect(row["aria-label"]).to be_nil
      expect(row.at_css(".index-list-sort-by, a")).to be_nil
      expect(row.at_css("span.tl-name.index-list-column-label").text).to eq("Name")
    end
  end
end
