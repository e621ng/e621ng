# frozen_string_literal: true

module WikiPagesHelper
  # Sortable columns of the wiki page index, see IndexSortHelper.
  WIKI_PAGE_INDEX_SORTS = {
    id: { "id_desc" => "descending", "id_asc" => "ascending" },
    title: { "title" => "ascending", "title_desc" => "descending" },
    post_count: { "post_count" => "descending", "post_count_asc" => "ascending" },
    updated_at: { "updated_at" => "descending", "updated_at_asc" => "ascending" },
  }.freeze

  # "time" is the older name of the default order, the last edited pages first.
  def wiki_page_sort_link(column, label, classes)
    current = current_index_order(WIKI_PAGE_INDEX_SORTS, default: "updated_at", aliases: { "time" => "updated_at" })
    index_sort_link(WIKI_PAGE_INDEX_SORTS, column, label, classes, current: current)
  end

  def link_to_wiki_or_new(text, tag = text)
    link_to(text, show_or_new_wiki_pages_path(title: tag))
  end

  def multiple_link_to_wiki_or_new(tags)
    safe_join(tags.map { |tag| link_to_wiki_or_new(tag) }, ", ")
  end

  def wiki_page_alias_and_implication_list(wiki_page)
    render "tags/alias_and_implication_list", tag: wiki_page.tag || Tag.new(name: wiki_page.title)
  end

  def wiki_page_outline(wiki_content, max_thumbs: 75)
    WikiTableOfContents.new(format_wiki_text(wiki_content.body, title: wiki_content.title, max_thumbs: max_thumbs).to_s)
  end

  # A directive on its own line renders as a paragraph containing only itself.
  WIKI_INCLUDE_HTML = %r{<p>\[include=([^\]<]+?)\]</p>}i
  MAX_WIKI_INCLUDES = 5

  # Renders a wiki body, replacing [include=title] lines with the body of that page.
  # Only one level deep: includes inside an included page render as links.
  def format_wiki_text(body, title: nil, expand_includes: true, max_thumbs: 75)
    html, post_ids = parse_dtext(body, allow_color: true, max_thumbs: max_thumbs)
    html = expand_wiki_includes(html, host: title, expand: expand_includes, thumb_budget: max_thumbs - post_ids.size)
    raw %(<div class="styled-dtext">#{html}</div>) # rubocop:disable Rails/OutputSafety
  end

  private

  def expand_wiki_includes(html, host:, expand:, thumb_budget:)
    titles = html.scan(WIKI_INCLUDE_HTML).map { |(raw_title)| wiki_include_title(raw_title) }.uniq
    return html if titles.empty?

    expanded = expand ? (titles - [host]).first(MAX_WIKI_INCLUDES) : []
    pages = expanded.empty? ? {} : WikiPage.where(title: expanded).index_by(&:title)

    html.gsub(WIKI_INCLUDE_HTML) do
      target = wiki_include_title(Regexp.last_match(1))
      page = pages[target]

      if expanded.exclude?(target)
        wiki_include_box("dtext-include-link", "Includes: ", target)
      elsif page.nil? || page.is_deleted? || page.parent.present? || page.body.blank?
        wiki_include_box("dtext-include-missing", "Missing wiki page: ", target)
      else
        inner, ids = parse_dtext(page.body, allow_color: true, max_thumbs: [thumb_budget, 0].max)
        thumb_budget -= ids.size
        inner = expand_wiki_includes(inner, host: nil, expand: false, thumb_budget: 0)
        tag.div(class: "dtext-include", data: { include: page.title }) do
          safe_join([
            tag.div(class: "dtext-include-source") { safe_join(["Included from ", link_to(page.pretty_title, wiki_page_path(page))]) },
            raw(inner), # rubocop:disable Rails/OutputSafety
          ])
        end.to_s
      end
    end
  end

  def wiki_include_title(raw_title)
    WikiPage.normalize_title(CGI.unescapeHTML(raw_title).strip)
  end

  def wiki_include_box(css_class, label, target)
    tag.div(class: "dtext-include #{css_class}") do
      safe_join([label, link_to(target.tr("_", " "), show_or_new_wiki_pages_path(title: target))])
    end.to_s
  end
end
