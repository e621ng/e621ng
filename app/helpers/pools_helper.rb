# frozen_string_literal: true

module PoolsHelper
  # Sortable columns of the pool index, see IndexSortHelper.
  POOL_INDEX_SORTS = {
    id: { "id_desc" => "descending", "id_asc" => "ascending" },
    name: { "name" => "ascending", "name_desc" => "descending" },
    post_count: { "post_count" => "descending", "post_count_asc" => "ascending" },
    updated_at: { "updated_at" => "descending", "updated_at_asc" => "ascending" },
    posts_updated_at: { "posts_updated_at" => "descending", "posts_updated_at_asc" => "ascending" },
  }.freeze

  # Labels of the update time column, which shows whichever of the two the list is sorted by.
  POOL_UPDATED_COLUMNS = { posts_updated_at: "Posts updated", updated_at: "Updated" }.freeze

  def recent_updated_pools
    pool_ids = session[:recent_pool_ids].to_s.scan(/\d+/)
    if pool_ids.any?
      Pool.where(["id IN (?)", pool_ids])
    else
      []
    end
  end

  # "created_at" sorts like the ID, and the pool index defaults to the pools whose posts changed recently.
  def pool_index_order
    current_index_order(POOL_INDEX_SORTS, default: "posts_updated_at", aliases: { "created_at" => "id_desc", "updated_at_desc" => "updated_at" })
  end

  def pool_updated_column
    POOL_INDEX_SORTS[:updated_at].key?(pool_index_order) ? :updated_at : :posts_updated_at
  end

  def pool_updated_column_name
    POOL_UPDATED_COLUMNS[pool_updated_column]
  end

  def pool_sort_link(column, label, classes)
    index_sort_link(POOL_INDEX_SORTS, column, label, classes, current: pool_index_order)
  end
end
