# frozen_string_literal: true

module PostSetsHelper
  # Sortable columns of the set index, see IndexSortHelper.
  POST_SET_INDEX_SORTS = {
    id: { "id_desc" => "descending", "id_asc" => "ascending" },
    name: { "name" => "ascending", "name_desc" => "descending" },
    post_count: { "post_count" => "descending", "post_count_asc" => "ascending" },
    updated_at: { "updated_at" => "descending", "updated_at_asc" => "ascending" },
  }.freeze

  # Only the plain set index sorts; the sets of a post or a maintainer ignore the order.
  def post_set_index_sortable?
    params[:post_id].blank? && params[:maintainer_id].blank?
  end

  # "created_at" sorts oldest first like "id_asc", and the older "postcount" and "update" orders sort like their
  # columns; no column sorts by the short name. The set index defaults to the newest sets.
  def post_set_sort_link(column, label, classes)
    aliases = { "created_at" => "id_asc", "postcount" => "post_count", "update" => "updated_at", "shortname" => nil }
    current = current_index_order(POST_SET_INDEX_SORTS, default: "id_desc", aliases: aliases)
    index_sort_link(POST_SET_INDEX_SORTS, column, label, classes, current: current)
  end
end
