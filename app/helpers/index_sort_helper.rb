# frozen_string_literal: true

# Sort links for index lists (see common/index_list.scss).
#
# Each page describes its sortable columns as a hash of `search[order]` values and their directions:
#
#   { id: { "id_desc" => "descending", "id_asc" => "ascending" }, name: { "name" => "ascending", "name_desc" => "descending" } }
#
# The first value of a column is what a click on it applies while the list is sorted by another column;
# a click on the sorted column switches to its other value. A column may also have a single value, for an
# order with no reverse (such as a workflow order); it is marked as sorted, but without a direction.
module IndexSortHelper
  # A link to the index sorted by the given column, keeping the other search params and dropping the page.
  # `current` is the order the index is sorted by, from current_index_order.
  # The link of the sorted column carries the current direction for screen readers.
  def index_sort_link(sorts, column, label, classes, current:)
    column_sorts = sorts.fetch(column)
    direction = column_sorts[current]
    # A column with a single order keeps it when clicked again.
    next_order = direction ? column_sorts.keys.find { |order| order != current } || current : column_sorts.keys.first

    query = request.query_parameters.except("page")
    search = query["search"].is_a?(Hash) ? query["search"] : {}
    url = url_for(params: query.merge("search" => search.merge("order" => next_order)))

    # A column with a single order has no direction to show.
    shown_direction = direction if column_sorts.size > 1
    mark = { "ascending" => "▲", "descending" => "▼" }[shown_direction]
    aria = direction ? { current: "true", label: ["#{label}, sorted", shown_direction].compact.join(" ") } : {}
    link_to(url, class: ["index-sort-link", classes], aria: aria) do
      safe_join([tag.span(label, class: "sort-label"), tag.span(mark, class: "sort-mark", aria: { hidden: true })])
    end
  end

  # The header row of an index list. With a sort link helper (such as :artist_sort_link), it is a <nav> that starts
  # with "Sort by"; without one, as for a list shown outside its index, it is a plain row of column labels.
  # The block gets a proc that renders a sortable column's header: its sort link, or else its plain label.
  #
  #   <%= index_list_header(sort_link: (:tag_relationship_sort_link if sortable), label: "Sort tag aliases") do |column| %>
  #     <%= column.call(:id, "ID", "trl-id") %>
  #     <span class="trl-to index-list-column-label">To</span>
  #   <% end %>
  def index_list_header(sort_link:, label:, &)
    column = ->(name, text, classes) do
      sort_link ? public_send(sort_link, name, text, classes) : tag.span(text, class: [classes, "index-list-column-label"])
    end
    content_tag(sort_link ? :nav : :div, class: "index-list-header", aria: { label: (label if sort_link) }) do
      safe_join([(tag.span("Sort by", class: "index-list-sort-by") if sort_link), capture(column, &)])
    end
  end

  # The `search[order]` the index is sorted by, as one of the values in `sorts`.
  # `aliases` maps other orders to the value they sort like, or to nil for an order no column sorts by;
  # anything unrecognized is the default order.
  # Sequential pages ("a123"/"b123", past the numbered page limit) always list by descending ID, whatever the order.
  def current_index_order(sorts, default:, aliases: {})
    return "id_desc" if request.query_parameters["page"].to_s.match?(/\A[ab]\d+\z/)

    search = request.query_parameters["search"]
    order = search.is_a?(Hash) ? search["order"].to_s : ""
    return aliases[order] if aliases.key?(order)
    return order if sorts.each_value.any? { |column_sorts| column_sorts.key?(order) }
    default
  end
end
