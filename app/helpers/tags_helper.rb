# frozen_string_literal: true

module TagsHelper
  # Sortable columns of the tag index, see IndexSortHelper.
  TAG_INDEX_SORTS = {
    id: { "id_desc" => "descending", "id_asc" => "ascending" },
    name: { "name" => "ascending", "name_desc" => "descending" },
    post_count: { "count" => "descending", "count_asc" => "ascending" },
  }.freeze

  # "date" and "post_count" are older names for the ID and post count orders, and no column sorts by
  # fuzzy search similarity. The tag index defaults to the most used tags.
  def tag_sort_link(column, label, classes)
    aliases = { "date" => "id_desc", "post_count" => "count", "similarity" => nil }
    current = current_index_order(TAG_INDEX_SORTS, default: "count", aliases: aliases)
    index_sort_link(TAG_INDEX_SORTS, column, label, classes, current: current)
  end

  def format_transitive_item(transitive)
    html = "<strong class=\"text-error\">#{transitive[0].to_s.titlecase}</strong> ".html_safe
    if transitive[0] == :alias
      html << "#{transitive[2]} -> #{transitive[3]} will become #{transitive[2]} -> #{transitive[4]}"
    else
      html << "#{transitive[2]} +> #{transitive[3]} will become #{transitive[4]} +> #{transitive[5]}"
    end
    html
  end
end
