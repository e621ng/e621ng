# frozen_string_literal: true

# Shared request examples for the sortable tag alias and implication indexes.
#
# Parameters:
#   factory_name  - FactoryBot factory symbol (e.g. :tag_alias)
#   index_path    - name of the index path helper (e.g. :tag_aliases_path)
RSpec.shared_examples "tag_relationship sortable list" do |factory_name, index_path|
  let!(:listed) { create(factory_name, antecedent_name: "listed_from", consequent_name: "listed_to") }

  def sort_link(column)
    response.parsed_body.at_css(".index-list-header a.trl-#{column}")
  end

  def sort_link_order(column)
    uri = URI.parse(sort_link(column)["href"])
    Rack::Utils.parse_nested_query(uri.query).dig("search", "order")
  end

  # The direction the list is sorted by this column, or nil when it is sorted by another one.
  def sorted(column)
    link = sort_link(column)
    return nil unless link["aria-current"] == "true"
    link["aria-label"][/sorted (\w+)\z/, 1]
  end

  it "renders the relationship with its ids and command buttons" do
    get send(index_path)
    route_key = listed.model_name.singular_route_key.dasherize
    item = response.parsed_body.at_css("li##{route_key}-#{listed.id}.tag-relationship-item")
    expect(item.at_css(".trl-id").text.strip).to eq("##{listed.id}")
    expect(item.at_css(".trl-from").text).to include("listed_from")
    expect(item.at_css(".trl-to").text).to include("listed_to")
    expect(item.at_css("##{route_key}-status-for-#{listed.id}").text.strip).to eq(listed.status)
    expect(item.at_css(".trl-actions .tag-relationship[data-relationship-id='#{listed.id}']")).not_to be_nil
  end

  it "marks the status column as sorted by default" do
    get send(index_path)
    expect(sorted(:status)).to eq("ascending")
    expect(sort_link_order(:status)).to eq("status")
    expect(sorted(:from)).to be_nil
    expect(sort_link_order(:from)).to eq("name")
  end

  it "reverses the order of the sorted column" do
    get send(index_path), params: { search: { order: "name" } }
    expect(sorted(:from)).to eq("ascending")
    expect(sort_link_order(:from)).to eq("name_desc")
    expect(sorted(:status)).to be_nil
  end

  it "treats the created_at order as the id column, and marks no column for the update time" do
    get send(index_path), params: { search: { order: "created_at" } }
    expect(sorted(:id)).to eq("descending")
    get send(index_path), params: { search: { order: "updated_at" } }
    expect(%i[id from status].map { |column| sorted(column) }).to all(be_nil)
  end

  it "marks no column for the vote score orders" do
    %w[score_desc score_asc].each do |order|
      get send(index_path), params: { search: { order: order } }
      expect(%i[id from status].map { |column| sorted(column) }).to all(be_nil)
    end
  end

  it "offers every sort link order in the search form" do
    get send(index_path)
    options = response.parsed_body.css("select#search_order option").pluck("value")
    expect(options).to include(*TagRelationshipsHelper::TAG_RELATIONSHIP_INDEX_SORTS.values.flat_map(&:keys))
  end

  it "keeps the other search params and drops the page" do
    get send(index_path), params: { search: { status: "pending", order: "id_desc" }, page: 2, limit: 10 }
    params = Rack::Utils.parse_nested_query(URI.parse(sort_link(:id)["href"]).query)
    expect(params).to eq("search" => { "status" => "pending", "order" => "id_asc" }, "limit" => "10")
  end
end
