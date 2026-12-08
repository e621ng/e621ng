# frozen_string_literal: true

module TagsHelper
  # Sortable columns of the tag index, see IndexSortHelper.
  TAG_INDEX_SORTS = {
    post_count: { "count" => "descending", "count_asc" => "ascending" },
    name: { "name" => "ascending", "name_desc" => "descending" },
  }.freeze

  # "post_count" is an older name for the post count order. Tag IDs aren't shown, so no column sorts by
  # creation ("date" is its older name) or by fuzzy search similarity. The tag index defaults to the most used tags.
  def tag_sort_link(column, label, classes)
    aliases = { "post_count" => "count", "id_desc" => nil, "id_asc" => nil, "date" => nil, "similarity" => nil }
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
