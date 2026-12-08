# frozen_string_literal: true

# rubocop:disable Rails/OutputSafety

module DtextHelper
  def dtext_ragel(text, **)
    raw parse_dtext(text, **)[0]
  end

  # Returns [html, post_ids] and registers the thumbnails for deferred loading.
  def parse_dtext(text, **)
    parsed = DText.parse(text, **)
    return ["", []] if parsed.nil?
    deferred_post_ids.merge(parsed[1]) if parsed[1].present? && respond_to?(:deferred_post_ids)
    [parsed[0], parsed[1] || []]
  rescue DText::Error
    ["", []]
  end

  def format_text(text, **options)
    # preserve the current inline behaviour
    if options[:inline]
      dtext_ragel(text, **options)
    else
      raw %(<div class="styled-dtext">#{dtext_ragel(text, **options)}</div>)
    end
  end

  BLOCK_TAG_PATTERN = %r{</?(?:p|div|br|hr|li|ul|ol|h[1-6]|blockquote|pre|table|thead|tbody|tr|td|th|details|summary)\b[^>]*>}i

  # excerpt: drop quotes (someone else's words) and spoilers, for search snippets
  def format_plaintext(text, excerpt: false)
    return "" if text.nil?
    html = format_text(text)
    if excerpt
      fragment = Nokogiri::HTML5.fragment(html)
      fragment.css("blockquote, .spoiler").each(&:remove)
      html = fragment.to_html
    end
    # Block tags separate words; inline ones sit inside them ("[b]word[/b].")
    html = html.gsub(BLOCK_TAG_PATTERN, " ")
    # Decoded so tag helpers escape it exactly once
    CGI.unescapeHTML(strip_tags(html)).squish
  end
end

# rubocop:enable Rails/OutputSafety
