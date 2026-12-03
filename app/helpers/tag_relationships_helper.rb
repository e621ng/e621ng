# frozen_string_literal: true

module TagRelationshipsHelper
  # Sortable columns of the tag alias and implication indexes, see IndexSortHelper.
  # Status sorts the requests in workflow order, pending first, and has no reverse.
  TAG_RELATIONSHIP_INDEX_SORTS = {
    id: { "id_desc" => "descending", "id_asc" => "ascending" },
    name: { "name" => "ascending", "name_desc" => "descending" },
    status: { "status" => "ascending" },
  }.freeze

  # "created_at" sorts like the ID, no column sorts by the update time, the tag count or the vote
  # score, and the indexes default to the pending requests first.
  def tag_relationship_sort_link(column, label, classes)
    aliases = { "created_at" => "id_desc", "updated_at" => nil, "tag_count" => nil, "score_desc" => nil, "score_asc" => nil }
    current = current_index_order(TAG_RELATIONSHIP_INDEX_SORTS, default: "status", aliases: aliases)
    index_sort_link(TAG_RELATIONSHIP_INDEX_SORTS, column, label, classes, current: current)
  end
end
