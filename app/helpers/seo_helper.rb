# frozen_string_literal: true

module SeoHelper
  # Site profiles serve the same records as the primary site, so search engines
  # are pointed at the primary copy.
  def canonical_url_for(path)
    "https://#{Danbooru.config.primary_value(:hostname)}#{path}"
  end

  # Numbered pages past the first; nil on page 1 and on sequential (a/b) pages.
  def seo_page_number(records)
    return nil unless records.pagination_mode == :numbered && records.current_page > 1
    records.current_page
  end

  def seo_page_suffix(records)
    page = seo_page_number(records)
    page ? " - Page #{page}" : ""
  end

  # Each numbered page is its own canonical. Sequential pages shift as content
  # is added, so they get none.
  def paginated_canonical_url(path, records)
    return nil unless records.pagination_mode == :numbered

    page = seo_page_number(records)
    canonical_url_for(page ? "#{path}?page=#{page}" : path)
  end

  # items: [[name, url], ...]; the last item may have no url
  def breadcrumb_json_ld(items)
    data = {
      "@context": "https://schema.org",
      "@type": "BreadcrumbList",
      itemListElement: items.each_with_index.map do |(name, url), index|
        { "@type": "ListItem", position: index + 1, name: name, item: url }.compact
      end,
    }
    # json_escape keeps user-supplied names from closing the script tag
    tag.script(json_escape(data.to_json).html_safe, type: "application/ld+json") # rubocop:disable Rails/OutputSafety
  end
end
