# frozen_string_literal: true

# Shared helpers and examples for the sortable index lists (IndexSortHelper).
#
# Usage, inside a request spec's index describe block:
#
#   include_context "with index sort links", "al"   # the list's column prefix: .al-name, .al-posts, ...
#
#   it_behaves_like "a sortable index list",
#                   path: :artists_path,
#                   sorts: ArtistsHelper::ARTIST_INDEX_SORTS,
#                   filter: { any_name_matches: "art*" },
#                   sort: { column: :name, order: "name", reversed: "name_desc" }
#
# `filter` is any search param that narrows the list. `sort` is a column that is sorted by `order`,
# and the order its header link switches to.

RSpec.shared_context "with index sort links" do |column_prefix|
  let(:index_sort_column_prefix) { column_prefix }

  # The header link of a column.
  def sort_link(column)
    response.parsed_body.at_css(".index-list-header a.#{index_sort_column_prefix}-#{column}")
  end

  # The order a column's header link sorts by.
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
end

RSpec.shared_examples "a sortable index list" do |path:, sorts:, filter:, sort:|
  it "offers every header order in the search form, so submitting it keeps the order" do
    get public_send(path)
    options = response.parsed_body.css("select#search_order option").pluck("value")
    expect(options).to include(*sorts.values.flat_map(&:keys))
  end

  it "keeps the other search params and drops the page" do
    get public_send(path), params: { search: { **filter, order: sort[:order] }, page: 2, limit: 10 }
    params = Rack::Utils.parse_nested_query(URI.parse(sort_link(sort[:column])["href"]).query)
    expect(params).to eq("search" => { **filter.stringify_keys, "order" => sort[:reversed] }, "limit" => "10")
  end

  it "keeps the search form closed when the list is only sorted" do
    get public_send(path), params: { search: { order: sort[:order] } }
    expect(response.parsed_body.at_css("#searchform")["style"]).to include("display:none")
  end

  it "opens the search form when the list is also filtered" do
    get public_send(path), params: { search: { **filter, order: sort[:order] } }
    expect(response.parsed_body.at_css("#searchform")["style"].to_s).not_to include("display:none")
  end
end
