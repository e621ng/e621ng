# frozen_string_literal: true

# Shared request examples for the sortable tag alias and implication indexes.
#
# Parameters:
#   factory_name  - FactoryBot factory symbol (e.g. :tag_alias)
#   index_path    - name of the index path helper (e.g. :tag_aliases_path)
RSpec.shared_examples "tag_relationship sortable list" do |factory_name, index_path|
  include_context "with index sort links", "trl"

  let!(:listed) { create(factory_name, antecedent_name: "listed_from", consequent_name: "listed_to") }

  it_behaves_like "a sortable index list",
                  path: index_path,
                  sorts: TagRelationshipsHelper::TAG_RELATIONSHIP_INDEX_SORTS,
                  filter: { status: "pending" },
                  sort: { column: :id, order: "id_desc", reversed: "id_asc" },
                  plain_option: { label: "Name", column: :from },
                  search_form_always_open: true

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

  it "leaves the votes empty for a request without a forum post" do
    get send(index_path)
    route_key = listed.model_name.singular_route_key.dasherize
    expect(listed.forum_post).to be_nil
    expect(response.parsed_body.at_css("li##{route_key}-#{listed.id} .trl-votes").text.strip).to be_empty
  end

  it "shows the vote counters of a request's forum post" do
    forum_post = create(:forum_post)
    listed.update_columns(forum_post_id: forum_post.id)
    get send(index_path)
    route_key = listed.model_name.singular_route_key.dasherize
    expect(response.parsed_body.at_css("li##{route_key}-#{listed.id} .trl-votes #forum-post-vote-overview-for-#{forum_post.id}")).not_to be_nil
  end

  it "marks the status column as sorted by default, without a direction as it has no reverse" do
    get send(index_path)
    expect(sort_link(:status)["aria-current"]).to eq("true")
    expect(sort_link(:status)["aria-label"]).to eq("Status, sorted")
    expect(sort_link(:status).at_css(".sort-mark").text).to be_empty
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
end
