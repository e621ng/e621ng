# frozen_string_literal: true

module ArtistsHelper
  # Sortable columns of the artist index, see IndexSortHelper.
  ARTIST_INDEX_SORTS = {
    id: { "id_desc" => "descending", "id_asc" => "ascending" },
    name: { "name" => "ascending", "name_desc" => "descending" },
    post_count: { "post_count" => "descending", "post_count_asc" => "ascending" },
    updated_at: { "updated_at" => "descending", "updated_at_asc" => "ascending" },
  }.freeze

  # "created_at" sorts like the ID, which is also the artist index's default.
  def artist_sort_link(column, label, classes)
    current = current_index_order(ARTIST_INDEX_SORTS, default: "id_desc", aliases: { "created_at" => "id_desc" })
    index_sort_link(ARTIST_INDEX_SORTS, column, label, classes, current: current)
  end

  def link_to_artist(name, hide_new_notice: false)
    return "" if name.blank?

    artist = Artist.find_by(name: name)

    if artist
      link_to(artist.name, short_artist_path(artist.name))
    else
      link = link_to(name, new_artist_path(artist: { name: name }))
      return link.html_safe if hide_new_notice
      notice = tag.span("*", class: "new-artist", title: "No artist with this name currently exists.")
      "#{link} #{notice}".html_safe
    end
  end

  def link_to_artists(names, hide_new_notice: false)
    names.compact_blank.map do |name|
      link_to_artist(name.downcase, hide_new_notice: hide_new_notice)
    end.join(", ").html_safe
  end
end
