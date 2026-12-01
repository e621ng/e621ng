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

  def format_plaintext(text)
    return "" if text.nil?
    # Decoded so tag helpers escape it exactly once
    CGI.unescapeHTML(strip_tags(format_text(text).gsub(/<[^>]+>/, " "))).squish
  end
end

# rubocop:enable Rails/OutputSafety
