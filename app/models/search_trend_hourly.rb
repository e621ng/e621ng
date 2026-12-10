# frozen_string_literal: true

class SearchTrendHourly < ApplicationRecord
  WINDOW_HOURS = 24.hours
  BASELINE_DAYS = 7

  TrendingTag = Struct.new(:tag, :search_count, :delta, :score)

  validates :tag, presence: true, tag_name: true, on: :create
  validates :tag, length: { in: 1..100 }
  validates :hour, presence: true
  validates :count, presence: true, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  validates :hour, uniqueness: { scope: [:tag] }

  scope :for_day, ->(day) {
    day_date = day.to_date
    where(hour: day_date.all_day)
  }
  scope :for_hour, ->(hour) { where(hour: hour.utc.beginning_of_hour).order(count: :desc, tag: :asc) }
  scope :for_tag, ->(tag) { where(tag: tag.to_s.downcase.strip) }

  scope :unprocessed, -> { where(processed: false) }
  scope :processed, -> { where(processed: true) }
  scope :unprocessed_before, ->(time) { unprocessed.where("hour < ?", time) }

  # Parse a raw tag query string, extract plain affirmative tags, and record them.
  # Tags with a `-` prefix (negated) are excluded entirely; tags with only a `~` prefix
  # have that prefix stripped before recording. Metatags (containing `:`) are ignored.
  # Errors in query parsing are logged and swallowed so the caller is never disrupted.
  def self.record_query!(query, hour: Time.now.utc.beginning_of_hour, ip: nil)
    return if query.blank? || !Setting.trends_enabled

    tokens = TagQuery.scan_recursive(
      query,
      flatten: true,
      strip_prefixes: false,
      delimit_groups: true,
      sort_at_level: false,
      normalize_at_level: false,
      strip_duplicates_at_level: true,
    )

    negated_stack = []
    tag_tokens = tokens.filter_map do |t|
      next if t.blank?
      if t.end_with?("(")
        negated_stack.push(t[/\A[-~]*/].include?("-") || negated_stack.last == true)
        next
      end
      if t == ")"
        negated_stack.pop
        next
      end
      next if t.include?(":") # skip metatags
      prefix = t[/\A[-~]*/]
      next if prefix.include?("-") || negated_stack.last == true
      t[prefix.length..].presence
    end

    # Normalize names (unicode NFC + downcase) then resolve aliases in one batch query,
    # then deduplicate — order matters since aliasing can introduce new duplicates.
    if tag_tokens.present?
      tag_tokens = TagAlias.to_aliased(tag_tokens.map { |t| Tag.normalize_name(t) }).uniq
      bulk_increment!(tag_tokens.map { |tag| { tag: tag, hour: hour } }, ip: ip)
    end
  rescue StandardError => e
    Rails.logger.warn("Failed to record search trends for query #{query.inspect}: #{e.class}: #{e.message}")
  end

  # Increment multiple tag-hour combinations efficiently in a single query
  def self.bulk_increment!(data, ip: nil)
    return if data.blank?
    return unless Setting.trends_enabled

    # Rate limiting check for IP (once per bulk operation)
    ip_limiter = ip_rate_limiter(ip) if ip.present?
    return if ip_limiter&.throttled?

    # Group by tag-hour pairs and sum counts
    grouped = data.group_by { |item| [item[:tag].to_s.downcase.strip, item[:hour].utc.beginning_of_hour] }

    values = []
    now = Time.now.utc
    processed_tags = []

    # Sorted so concurrent upserts lock rows in the same order and can't deadlock
    grouped.sort_by(&:first).each do |(tag, hour_time), items|
      next if tag.blank?
      next unless valid_tag?(tag)
      next if SearchTrendBlacklist.blacklisted?(tag)

      # Rate limiting check for tag
      next if tag_rate_limiter(tag).throttled?

      count = items.length
      values << "(#{connection.quote(tag)}, #{connection.quote(hour_time)}, #{count}, false, #{connection.quote(now)}, #{connection.quote(now)})"
      processed_tags << tag
    end

    return if values.empty?

    values_sql = values.join(", ")
    sql = <<~SQL.squish
      INSERT INTO search_trend_hourlies (tag, hour, count, processed, created_at, updated_at)
      VALUES #{values_sql}
      ON CONFLICT (tag, hour)
      DO UPDATE SET count = search_trend_hourlies.count + EXCLUDED.count, updated_at = EXCLUDED.updated_at
    SQL
    connection.execute(sql)

    # Increment rate limit counters after successful database operation
    ip_limiter&.hit!

    processed_tags.each do |tag|
      tag_rate_limiter(tag).hit!
    end
  end

  def self.ip_rate_limiter(ip)
    RateLimiter.new("trends:ip:#{ip}", limit: Setting.trends_ip_limit, period: Setting.trends_ip_window.seconds)
  end

  def self.tag_rate_limiter(tag)
    RateLimiter.new("trends:tag:#{tag}", limit: Setting.trends_tag_limit, period: Setting.trends_tag_window.seconds)
  end

  # Find tags searched notably more than usual in the last WINDOW_HOURS.
  # Baseline = the larger of the previous window and the daily average over the
  # BASELINE_DAYS full days before the current window.
  # Ranked by (current + k) / (baseline + k) with k = min_today; k damps small
  # tags so a jump from near-zero doesn't get an unbounded ratio.
  def self.rising(at: Time.now.utc, limit: 6, min_today: 10, min_delta: 10, min_ratio: 2.0)
    current_end = at.utc
    current_start = current_end - WINDOW_HOURS
    previous_start = current_start - WINDOW_HOURS
    smoothing = [min_today, 1].max

    current_counts = where(hour: current_start..current_end)
                     .group(:tag)
                     .having("SUM(search_trend_hourlies.count) >= ?", min_today)
                     .sum(:count)
    return [] if current_counts.empty?

    candidates = current_counts.keys
    # Exclusive end to avoid overlap with the current window
    previous_counts = where(tag: candidates, hour: previous_start...current_start)
                      .group(:tag)
                      .sum(:count)

    # Only days that end before the current window starts
    last_day = current_start.to_date - 1
    daily_totals = SearchTrend.where(tag: candidates, day: (last_day - (BASELINE_DAYS - 1))..last_day)
                              .group(:tag)
                              .sum(:count)

    trending = current_counts.filter_map do |tag, current_count|
      previous_count = previous_counts[tag] || 0
      delta = current_count - previous_count
      next if delta < min_delta

      baseline = [previous_count, daily_totals.fetch(tag, 0) / BASELINE_DAYS.to_f].max
      score = (current_count + smoothing).to_f / (baseline + smoothing)
      next if score < min_ratio

      TrendingTag.new(tag, current_count, delta, score)
    end

    trending.sort_by { |t| [-t.score, -t.search_count, t.tag] }.first(limit)
  end

  def self.rising_tags_list
    Cache.fetch("rising_tags", expires_in: 15.minutes) { compute_rising_tags_list }
  end

  def self.warm_rising_tags_cache!
    result = compute_rising_tags_list
    Cache.write("rising_tags", result, expires_in: 20.minutes)
    result
  end

  # Delete old processed hourly records to prevent the table from growing unbounded.
  # Called during daily maintenance so the hourly buffer stays bounded.
  def self.prune!
    cutoff = Time.now.utc - 48.hours
    processed
      .where("hour < ?", cutoff)
      .in_batches(load: false)
      .delete_all
  end

  def self.search(params)
    q = super

    if params[:name_matches].present?
      q = q.where_ilike(:tag, Tag.normalize_name(params[:name_matches]))
    end

    q
  end

  private

  private_class_method def self.valid_tag?(tag)
    return false unless tag.length.between?(1, 100)
    record = new(tag: tag, hour: Time.now.utc)
    TagNameValidator.new(attributes: [:tag]).validate_each(record, :tag, tag)
    record.errors[:tag].empty?
  end

  private_class_method def self.compute_rising_tags_list
    tags = rising(min_today: Setting.trends_min_today, min_delta: Setting.trends_min_delta, min_ratio: Setting.trends_min_ratio).map(&:tag)
    aliased_tags = TagAlias.to_aliased(tags)
    tag_data = Tag.where(name: aliased_tags).index_by(&:name)
    aliased_tags.map do |tag|
      {
        name: tag,
        pretty_name: tag.gsub(/_+/, " "),
        post_count: tag_data[tag]&.post_count || 0,
        category: tag_data[tag]&.category || 0,
      }
    end
  end
end
