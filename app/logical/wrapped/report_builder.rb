# frozen_string_literal: true

module Wrapped
  # Builds the e621 Wrapped (year-in-review) payload for one user and one Wrapped year.
  # The payload shape is the contract with the external Wrapped app; bump SCHEMA_VERSION
  # whenever it changes.
  #
  # Everything is aggregated in SQL over indexed (user, time) ranges. The only per-row
  # Ruby work is a single streaming pass over the period's favorited posts to pick
  # example/featured/top posts.
  class ReportBuilder
    SCHEMA_VERSION = 1
    STATEMENT_TIMEOUT = "120s"

    GENERAL = TagCategory::MAPPING["general"]
    ARTIST = TagCategory::MAPPING["artist"]
    COPYRIGHT = TagCategory::MAPPING["copyright"]
    CHARACTER = TagCategory::MAPPING["character"]
    SPECIES = TagCategory::MAPPING["species"]

    LIST_CATEGORIES = [GENERAL, ARTIST, COPYRIGHT, CHARACTER, SPECIES].freeze
    DISTINCTIVE_CATEGORIES = [GENERAL, SPECIES].freeze
    FEATURED_CATEGORIES = [GENERAL, SPECIES, CHARACTER, ARTIST].freeze

    TOP_TAGS = 10
    DISTINCTIVE_MIN_COUNT = 3
    RISING_TAGS = 5
    RISING_MIN_COUNT = 5
    TOP_POSTS = 9
    TOP_UPLOADS = 3
    # A tag is dropped from a top list when a more specific candidate tag that implies it
    # covers at least this share of its count. Umbrella tags ("mammal", "canine") are spread
    # over many children, so a low threshold keeps lists specific ("fox", "wolf") while a
    # child seen on only a handful of posts doesn't hide its parent.
    DEDUP_COVERAGE = 0.1
    BATCH_SIZE = 2_000

    # Artist "tags" that are not really artists.
    NON_ARTIST_TAGS = %w[
      conditional_dnp unknown_artist unknown_artist_signature anonymous_artist sound_warning
      epilepsy_warning third-party_edit avoid_posting artist_request
    ].freeze

    NO_IMAGE_EXTENSIONS = %w[swf].freeze

    attr_reader :user, :year, :period_start, :period_end, :time_zone

    def self.period_for(year)
      boundary = Danbooru.config.wrapped_period_boundary
      start = Time.utc(year - 1, boundary[:month], boundary[:day])
      finish = Time.utc(year, boundary[:month], boundary[:day])
      [start, finish]
    end

    def initialize(user, year, now: Time.current)
      @user = user
      @year = year
      @period_start, @period_end = self.class.period_for(year)
      @generated_at = now.utc
      # A preview of a running year only covers activity up to now.
      @data_end = [@period_end, @generated_at].min
      @time_zone = ActiveSupport::TimeZone[user.time_zone.to_s] || ActiveSupport::TimeZone["UTC"]
      @blacklisted = Set.new(Danbooru.config.wrapped_image_blacklisted_tags)
      @user_blacklist = UserBlacklist.new(user.blacklisted_tags)
    end

    def iana_zone
      @time_zone.tzinfo.name
    end

    def final?
      @generated_at >= @period_end
    end

    def build
      old_safe_mode = CurrentUser.safe_mode?
      CurrentUser.scoped(user) do
        CurrentUser.safe_mode = false # Wrapped is e621-only
        ApplicationRecord.transaction do
          ApplicationRecord.connection.execute("SET LOCAL statement_timeout = '#{STATEMENT_TIMEOUT}'")
          build_payload
        end
      end
    ensure
      CurrentUser.safe_mode = old_safe_mode
    end

    private

    def build_payload
      {
        schema_version: SCHEMA_VERSION,
        year: year,
        final: final?,
        generated_at: iso(@generated_at),
        period: { start: iso(period_start), end: iso(period_end) },
        time_zone: iana_zone,
        user: user_section,
        favorites: favorites_section,
        votes: votes_section,
        uploads: uploads_section,
        contributions: contributions_section,
        lifetime: lifetime_section,
        categories: LIST_CATEGORIES.to_h { |id| [id.to_s, TagCategory::REVERSE_MAPPING[id]] },
      }
    end

    ### Sections ###

    def user_section
      avatar = user.avatar_id.present? ? Post.find_by(id: user.avatar_id) : nil
      {
        id: user.id,
        name: user.name,
        level_string: user.level_string,
        created_at: iso(user.created_at),
        avatar: avatar && post_ref(avatar),
      }
    end

    def favorites_section
      fav_scope = "favorites f WHERE f.user_id = :user_id AND f.created_at >= :start AND f.created_at < :finish"
      count = select_value("SELECT COUNT(*) FROM #{fav_scope}").to_i
      previous_count = select_value(
        "SELECT COUNT(*) FROM favorites f WHERE f.user_id = :user_id AND f.created_at >= :prev_start AND f.created_at < :start",
      ).to_i

      tag_counts = favorite_tag_counts(period_start, @data_end)
      stats = tag_stats(tag_counts, count)
      top_tags = LIST_CATEGORIES.to_h do |category|
        candidates = stats.select { |s| s[:category] == category }.sort_by { |s| [-s[:count], s[:name]] }
        [category.to_s, dedup(candidates).first(TOP_TAGS)]
      end
      distinctive = stats
                    .select { |s| DISTINCTIVE_CATEGORIES.include?(s[:category]) && s[:count] >= DISTINCTIVE_MIN_COUNT }
                    .sort_by { |s| [-s[:rank_score], s[:name]] }
      distinctive = dedup(distinctive).first(TOP_TAGS)

      featured_weights = featured_weights(stats)
      example_tags = Set.new((top_tags.values.flatten + distinctive).pluck(:name))
      picks = scan_favorited_posts(example_tags, featured_weights)

      attach = ->(s) { public_tag_stat(s, picks[:examples][s[:name]]) }

      {
        count: count,
        previous_count: previous_count,
        by_month: histogram("SELECT EXTRACT(MONTH FROM #{local('f.created_at')})::int - 1 AS k, COUNT(*) FROM #{fav_scope} GROUP BY 1", 12),
        by_weekday: histogram("SELECT EXTRACT(DOW FROM #{local('f.created_at')})::int AS k, COUNT(*) FROM #{fav_scope} GROUP BY 1", 7),
        by_hour: histogram("SELECT EXTRACT(HOUR FROM #{local('f.created_at')})::int AS k, COUNT(*) FROM #{fav_scope} GROUP BY 1", 24),
        busiest_day: busiest_day(fav_scope),
        longest_streak: longest_streak(fav_scope),
        active_days: select_value("SELECT COUNT(DISTINCT (#{local('f.created_at')})::date) FROM #{fav_scope}").to_i,
        first: first_favorite,
        rating_split: rating_split,
        top_tags: top_tags.transform_values { |list| list.map(&attach) },
        distinctive_tags: distinctive.map(&attach),
        rising_tags: rising_tags(stats),
        top_posts: picks[:top_posts].map { |id| post_ref(posts_by_id[id]) },
        featured_post: picks[:featured] && post_ref(posts_by_id[picks[:featured]]),
      }
    end

    def votes_section
      scope = "post_votes v WHERE v.user_id = :user_id AND v.created_at >= :start AND v.created_at < :finish"
      up, down = select_rows("SELECT COUNT(*) FILTER (WHERE v.score > 0), COUNT(*) FILTER (WHERE v.score < 0) FROM #{scope}").first
      {
        up: up.to_i,
        down: down.to_i,
        by_month: histogram("SELECT EXTRACT(MONTH FROM #{local('v.created_at')})::int - 1 AS k, COUNT(*) FROM #{scope} AND v.score <> 0 GROUP BY 1", 12),
      }
    end

    def uploads_section
      scope = "posts p WHERE p.uploader_id = :user_id AND p.created_at >= :start AND p.created_at < :finish"
      count, deleted, pending, score_total, fav_total = select_rows(<<~SQL.squish).first
        SELECT COUNT(*), COUNT(*) FILTER (WHERE p.is_deleted), COUNT(*) FILTER (WHERE p.is_pending),
               COALESCE(SUM(p.score), 0), COALESCE(SUM(p.fav_count), 0)
        FROM #{scope}
      SQL
      top_ids = select_rows("SELECT p.id FROM #{scope} ORDER BY p.fav_count DESC, p.id LIMIT #{TOP_UPLOADS}").flatten
      top = Post.where(id: top_ids).index_by(&:id)
      {
        count: count.to_i,
        deleted: deleted.to_i,
        pending: pending.to_i,
        score_total: score_total.to_i,
        fav_total: fav_total.to_i,
        top: top_ids.filter_map { |id| top[id] && post_ref(top[id]) },
      }
    end

    def contributions_section
      edits, added, removed = select_rows(<<~SQL.squish).first
        SELECT COUNT(*), COALESCE(SUM(cardinality(pv.added_tags)), 0), COALESCE(SUM(cardinality(pv.removed_tags)), 0)
        FROM post_versions pv
        WHERE pv.updater_id = :user_id AND pv.updated_at >= :start AND pv.updated_at < :finish AND pv.version > 1
      SQL
      comments, comment_score = select_rows(<<~SQL.squish).first
        SELECT COUNT(*), COALESCE(SUM(c.score), 0) FROM comments c
        WHERE c.creator_id = :user_id AND c.created_at >= :start AND c.created_at < :finish
      SQL
      {
        post_edits: edits.to_i,
        tags_added: added.to_i,
        tags_removed: removed.to_i,
        notes: count_in("note_versions", "updater_id", "updated_at"),
        wiki_edits: count_in("wiki_page_versions", "updater_id", "updated_at"),
        pool_edits: count_in("pool_versions", "updater_id", "updated_at"),
        sets_created: count_in("post_sets", "creator_id"),
        comments: comments.to_i,
        comment_score_total: comment_score.to_i,
        forum_posts: count_in("forum_posts", "creator_id"),
        blips: count_in("blips", "creator_id"),
      }
    end

    def lifetime_section
      status = UserStatus.find_by(user_id: user.id)
      {
        favorites: status&.favorite_count.to_i,
        uploads: status&.post_count.to_i,
        post_edits: status&.post_update_count.to_i,
        comments: status&.comment_count.to_i,
        member_days: ((@data_end - user.created_at) / 1.day).floor,
      }
    end

    ### Favorites helpers ###

    def favorite_tag_counts(from, to)
      select_rows(<<~SQL.squish, start: from, finish: to)
        SELECT t.name, t.category, t.post_count, COUNT(*) AS n
        FROM favorites f
        JOIN posts p ON p.id = f.post_id
        CROSS JOIN LATERAL unnest(string_to_array(p.tag_string, ' ')) AS tn(name)
        JOIN tags t ON t.name = tn.name
        WHERE f.user_id = :user_id AND f.created_at >= :start AND f.created_at < :finish
        GROUP BY t.name, t.category, t.post_count
      SQL
    end

    def tag_stats(rows, total)
      return [] if total == 0

      rows.filter_map do |name, category, post_count, n|
        category = category.to_i
        n = n.to_i
        next if @blacklisted.include?(name)
        next if category == ARTIST && NON_ARTIST_TAGS.include?(name)

        share = n.to_f / total
        site_share = post_count.to_f / active_post_count
        vs_site = share / [site_share, 1e-9].max
        vs_site = [vs_site, 0.01].max
        relative = [vs_site, 100].min / 100.0
        rank = share + relative > 0 ? 2 * share * relative / (share + relative) : 0.0
        { name: name, category: category, count: n.to_i, share: share, site_share: site_share, vs_site: vs_site, rank_score: rank }
      end
    end

    # Drops a tag when a more specific listed tag that implies it covers most of its count.
    def dedup(candidates)
      pool = candidates.first(TOP_TAGS * 3)
      implied = TagImplication.descendants_with_originals(pool.pluck(:name))
      pool.reject do |general|
        pool.any? do |specific|
          specific[:name] != general[:name] &&
            implied[specific[:name]]&.include?(general[:name]) &&
            specific[:count] >= general[:count] * DEDUP_COVERAGE
        end
      end
    end

    def featured_weights(stats)
      FEATURED_CATEGORIES.each_with_object({}) do |category, weights|
        top = stats.select { |s| s[:category] == category }.max_by(TOP_TAGS) { |s| s[:rank_score] }
        best = top.first&.dig(:rank_score).to_f
        next if best <= 0

        top.each { |s| weights[s[:name]] = (weights[s[:name]] || 0) + (s[:rank_score] / best) }
      end
    end

    def rising_tags(stats)
      return [] if stats.empty?

      previous_total = select_value(
        "SELECT COUNT(*) FROM favorites f WHERE f.user_id = :user_id AND f.created_at >= :prev_start AND f.created_at < :start",
      ).to_i
      previous = favorite_tag_counts(previous_start, period_start).to_h { |name, _c, _pc, n| [name, n.to_f / [previous_total, 1].max] }
      stats
        .select { |s| LIST_CATEGORIES.include?(s[:category]) && s[:count] >= RISING_MIN_COUNT }
        .map { |s| s.merge(previous_share: previous.fetch(s[:name], 0.0)) }
        .select { |s| s[:share] > s[:previous_share] }
        .sort_by { |s| [-(s[:share] - s[:previous_share]), s[:name]] }
        .first(RISING_TAGS)
        .map { |s| { name: s[:name], category: s[:category], share: s[:share].round(4), previous_share: s[:previous_share].round(4) } }
    end

    # One streaming pass over the period's favorited posts.
    def scan_favorited_posts(example_tags, weights)
      examples = {}   # tag => [score, id]
      top = []        # [score, id]
      featured = nil  # [value, id]
      last_id = 0

      loop do
        rows = select_rows(<<~SQL.squish, last_id: last_id)
          SELECT f.id, p.id, p.tag_string, p.score, p.rating, p.is_deleted, p.file_ext
          FROM favorites f JOIN posts p ON p.id = f.post_id
          WHERE f.user_id = :user_id AND f.created_at >= :start AND f.created_at < :finish AND f.id > :last_id
          ORDER BY f.id LIMIT #{BATCH_SIZE}
        SQL
        break if rows.empty?

        rows.each do |row|
          _fav_id, post_id, tag_string, score, rating, is_deleted, file_ext = row
          post_id = post_id.to_i
          score = score.to_i
          tags = tag_string.to_s.split
          next unless image_candidate?(tags, rating, boolean(is_deleted), file_ext)

          tags.select { |tag| example_tags.include?(tag) }.each do |tag|
            examples[tag] = [score, post_id] if examples[tag].nil? || score > examples[tag][0]
          end
          top << [score, post_id]
          top = top.max_by(TOP_POSTS) { |s, id| [s, -id] } if top.size > TOP_POSTS * 4

          weight = tags.sum { |t| weights.fetch(t, 0) }
          next if weight <= 0

          value = weight / (tags.size**0.2) * ([score, 1].max**0.1)
          featured = [value, post_id] if featured.nil? || value > featured[0]
        end
        last_id = rows.last[0].to_i
      end

      top_ids = top.max_by(TOP_POSTS) { |s, id| [s, -id] }.map(&:last)
      result = { examples: examples.transform_values(&:last), top_posts: top_ids, featured: featured&.last }
      @posts_by_id = Post.where(id: result[:examples].values + top_ids + [result[:featured]].compact).index_by(&:id)
      result
    end

    def posts_by_id
      @posts_by_id || {}
    end

    def public_tag_stat(stat, example_id)
      {
        name: stat[:name],
        count: stat[:count],
        share: stat[:share].round(4),
        site_share: stat[:site_share].round(6),
        vs_site: stat[:vs_site].round(2),
        rank_score: stat[:rank_score].round(4),
        example_post: example_id && posts_by_id[example_id] ? post_ref(posts_by_id[example_id]) : nil,
      }
    end

    def first_favorite
      fav = Favorite.where(user_id: user.id, created_at: period_start...@data_end).order(:created_at, :id).first
      return nil if fav.nil?

      post = Post.find_by(id: fav.post_id)
      post && { favorited_at: iso(fav.created_at), post: post_ref(post) }
    end

    def rating_split
      rows = select_rows(<<~SQL.squish)
        SELECT p.rating, COUNT(*) FROM favorites f JOIN posts p ON p.id = f.post_id
        WHERE f.user_id = :user_id AND f.created_at >= :start AND f.created_at < :finish
        GROUP BY p.rating
      SQL
      split = { s: 0, q: 0, e: 0 }
      rows.each { |rating, n| split[rating.to_sym] = n.to_i if split.key?(rating.to_sym) }
      split
    end

    def busiest_day(fav_scope)
      date, n = select_rows(<<~SQL.squish).first
        SELECT (#{local('f.created_at')})::date AS d, COUNT(*) AS n FROM #{fav_scope}
        GROUP BY 1 ORDER BY n DESC, d LIMIT 1
      SQL
      date && { date: date.to_s, count: n.to_i }
    end

    # Gaps-and-islands over distinct local dates.
    def longest_streak(fav_scope)
      days, first, last = select_rows(<<~SQL.squish).first
        WITH d AS (SELECT DISTINCT (#{local('f.created_at')})::date AS day FROM #{fav_scope}),
             g AS (SELECT day, day - (ROW_NUMBER() OVER (ORDER BY day))::int AS grp FROM d)
        SELECT COUNT(*) AS days, MIN(day), MAX(day) FROM g GROUP BY grp ORDER BY days DESC, MIN(day) LIMIT 1
      SQL
      days && { days: days.to_i, start: first.to_s, end: last.to_s }
    end

    ### Posts ###

    def image_candidate?(tags, rating, is_deleted, file_ext)
      return false if is_deleted || NO_IMAGE_EXTENSIONS.include?(file_ext)
      return false if tags.any? { |t| @blacklisted.include?(t) }
      !@user_blacklist.match?(tags, rating)
    end

    def post_ref(post)
      tags = post.tag_array
      allowed = image_candidate?(tags, post.rating, post.is_deleted?, post.file_ext) && post.visible?
      {
        id: post.id,
        rating: post.rating,
        file_ext: post.file_ext,
        width: post.image_width,
        height: post.image_height,
        score: post.score,
        fav_count: post.fav_count,
        is_deleted: post.is_deleted?,
        image_allowed: allowed,
        preview_url: allowed ? absolute_url(post.preview_file_url) : nil,
        sample_url: allowed ? absolute_url(post.sample_url) : nil,
      }
    end

    # The Wrapped app lives on another host, so local-storage paths ("/data/...") need a host.
    def absolute_url(url)
      return url unless url.to_s.start_with?("/")

      scheme = Rails.env.production? ? "https" : "http"
      "#{scheme}://#{Danbooru.config.hostname}#{url}"
    end

    def active_post_count
      @active_post_count ||= Cache.fetch("wrapped-active-post-count", expires_in: 1.day) do
        [Post.where(is_deleted: false).count, 1].max
      end
    end

    ### SQL helpers ###

    def previous_start
      period_start - (period_end - period_start)
    end

    # Converts a UTC `timestamp without time zone` column to the user's local wall time.
    def local(column)
      "((#{column} AT TIME ZONE 'UTC') AT TIME ZONE #{ApplicationRecord.connection.quote(iana_zone)})"
    end

    # Version tables pass updated_at to match their (updater_id, updated_at) indexes and the edit
    # throttles; content tables keep created_at, since their updated_at moves on every edit.
    def count_in(table, user_column, time_column = "created_at")
      select_value(<<~SQL.squish).to_i
        SELECT COUNT(*) FROM #{table} x
        WHERE x.#{user_column} = :user_id AND x.#{time_column} >= :start AND x.#{time_column} < :finish
      SQL
    end

    def histogram(sql, size)
      buckets = Array.new(size, 0)
      select_rows(sql).each { |k, n| buckets[k.to_i] = n.to_i if k.to_i.between?(0, size - 1) }
      buckets
    end

    def binds
      { user_id: user.id, start: period_start, finish: @data_end, prev_start: previous_start }
    end

    def select_rows(sql, extra = {})
      ApplicationRecord.connection.select_rows(ApplicationRecord.sanitize_sql_array([sql, binds.merge(extra)]))
    end

    def select_value(sql, extra = {})
      ApplicationRecord.connection.select_value(ApplicationRecord.sanitize_sql_array([sql, binds.merge(extra)]))
    end

    def boolean(value)
      ActiveModel::Type::Boolean.new.cast(value)
    end

    def iso(time)
      time&.utc&.iso8601
    end
  end
end
