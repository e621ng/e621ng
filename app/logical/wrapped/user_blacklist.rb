# frozen_string_literal: true

module Wrapped
  # A conservative, server-side subset of the client-side blacklist: a line matches when
  # all of its plain tags are present, none of its `-tag`s are, and its `rating:` (if any)
  # matches. `~tag` groups count as "any of". Lines using other metatags are ignored,
  # since we cannot evaluate them here. Used only to keep blacklisted posts out of Wrapped
  # imagery, so ignoring an unsupported line never exposes more than e621 itself would.
  class UserBlacklist
    Line = Struct.new(:required, :excluded, :any, :ratings)

    RATINGS = { "s" => "s", "safe" => "s", "q" => "q", "questionable" => "q", "e" => "e", "explicit" => "e" }.freeze

    def initialize(text)
      @lines = text.to_s.split("\n").filter_map { |line| parse(line) }
    end

    def match?(tags, rating)
      return false if @lines.empty?

      tag_set = tags.is_a?(Set) ? tags : tags.to_set
      @lines.any? do |line|
        line.required.all? { |t| tag_set.include?(t) } &&
          line.excluded.none? { |t| tag_set.include?(t) } &&
          (line.any.empty? || line.any.any? { |t| tag_set.include?(t) }) &&
          (line.ratings.nil? || line.ratings.include?(rating))
      end
    end

    private

    def parse(line)
      line = line.sub(/#.*/, "").strip.downcase
      return nil if line.empty?

      parsed = Line.new([], [], [], nil)
      line.split.each do |token|
        if token.start_with?("rating:", "-rating:")
          rating = RATINGS[token.split(":", 2).last]
          return nil if rating.nil?

          ratings = token.start_with?("-") ? (RATINGS.values.uniq - [rating]) : [rating]
          parsed.ratings = parsed.ratings ? (parsed.ratings & ratings) : ratings
        elsif token.include?(":") || token.include?("*")
          return nil # unsupported metatag or wildcard
        elsif token.start_with?("-")
          parsed.excluded << token.delete_prefix("-")
        elsif token.start_with?("~")
          parsed.any << token.delete_prefix("~")
        else
          parsed.required << token
        end
      end
      return nil if parsed.required.empty? && parsed.any.empty? && parsed.ratings.nil?

      parsed
    end
  end
end
