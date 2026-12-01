# frozen_string_literal: true

module IqdbProxy
  class Error < StandardError; end
  class BusyError < Error; end
  class CircuitOpenError < Error; end
  class TooLargeError < Error; end

  IQDB_NUM_PIXELS = 128

  CIRCUIT_FAILURES_KEY = "iqdb:circuit:failures"
  CIRCUIT_OPEN_KEY     = "iqdb:circuit:open"
  ANON_LOCKDOWN_KEY    = "iqdb:anon:lockdown"

  # Atomic INCR; sets expiry only on first write to implement a fixed-window counter.
  INCR_WITH_EXPIRY = <<~LUA
    local v = redis.call('incr', KEYS[1])
    if v == 1 then redis.call('expire', KEYS[1], ARGV[1]) end
    return v
  LUA

  module_function

  def endpoint
    Danbooru.config.iqdb_server
  end

  def enabled?
    endpoint.present?
  end

  def make_request(path, request_type, body = nil)
    opts = Danbooru.config.faraday_options.deep_merge(request: { timeout: Danbooru.config.iqdb_read_timeout })
    conn = Faraday.new(opts)

    headers = { content_type: "application/json" }
    if Danbooru.config.iqdb_secret.present?
      headers[:authorization] = "Bearer #{Danbooru.config.iqdb_secret}"
    end

    conn.send(request_type, endpoint + path, body&.to_json, headers)
  rescue Faraday::Error
    raise Error, "This service is temporarily unavailable. Please try again later."
  end

  def update_post(post)
    return unless post.has_preview?

    thumb = generate_thumbnail(post.preview_file_path)
    raise Error, "failed to generate thumb for #{post.id}" unless thumb

    response = make_request("/images/#{post.id}", :post, get_channels_data(thumb))
    raise Error, "iqdb request failed" if response.status != 200
  end

  def remove_post(post_id)
    response = make_request("/images/#{post_id}", :delete)
    raise Error, "iqdb request failed" if response.status != 200
  end

  def query_post(post_id, score_cutoff, v2_format: false)
    post_id = post_id.to_i
    return [] if post_id <= 0

    check_circuit!
    with_query_semaphore do
      response = record_circuit_outcome { make_request("/query", :post, { post_id: post_id }) }
      return [] if response.status != 200

      process_iqdb_result(JSON.parse(response.body), score_cutoff, v2_format: v2_format)
    end
  end

  def query_url(image_url, score_cutoff, v2_format: false)
    # No retries: a dead host should cost one timeout, not three, while the user holds a throttle slot.
    file = Downloads::File.new(image_url).download!(retries: 0)
    query_file(file, score_cutoff, v2_format: v2_format)
  end

  def query_file(file, score_cutoff, v2_format: false)
    check_dimensions!(file.path)
    check_circuit!
    with_query_semaphore do
      thumb = generate_thumbnail(file.path)
      return [] unless thumb

      response = record_circuit_outcome { make_request("/query", :post, get_channels_data(thumb)) }
      return [] if response.status != 200

      process_iqdb_result(JSON.parse(response.body), score_cutoff, v2_format: v2_format)
    end
  end

  def query_hash(hash, score_cutoff, v2_format: false)
    check_circuit!
    with_query_semaphore do
      response = record_circuit_outcome { make_request("/query", :post, { hash: hash }) }
      return [] if response.status != 200

      process_iqdb_result(JSON.parse(response.body), score_cutoff, v2_format: v2_format)
    end
  end

  def process_iqdb_result(json, score_cutoff, v2_format: false)
    raise Error, "Server returned an error. Most likely the url is not found." unless json.is_a?(Array)

    json.filter! { |entry| (entry["score"] || 0) >= (score_cutoff.presence || 60).to_i }

    post_ids = json.pluck("post_id").compact
    posts = Post.where(id: post_ids).includes(:uploader).index_by(&:id)
    Post.preload_stats!(posts.values)

    json.map do |x|
      post = posts[x["post_id"]]
      next if post.blank? # Skip deleted or missing posts
      x["post"] = v2_format ? PostBlueprint.render_as_hash(post, view: :basic) : post
      x
    end.compact
  end

  # Rejects images over the upload limits using only the header. Formats like PNG can't
  # shrink on load, so the thumbnail would otherwise decode every declared pixel.
  def check_dimensions!(file_path)
    width, height = VipsCommand.dimensions(file_path)
    return if width * height <= Danbooru.config.max_image_resolution && width <= Danbooru.config.max_image_width && height <= Danbooru.config.max_image_height

    raise TooLargeError, "The image is too large to search (#{width}x#{height}; max: #{Danbooru.config.max_image_resolution / 1_000_000} megapixels, #{Danbooru.config.max_image_width}x#{Danbooru.config.max_image_height})."
  rescue VipsCommand::Error
    # Unreadable files are reported by generate_thumbnail.
    nil
  end

  # Pixels of the image scaled to IQDB_NUM_PIXELS square (see VipsCommand.read_v), or nil.
  def generate_thumbnail(file_path)
    thumbnail = VipsCommand.thumbnail(file_path, IQDB_NUM_PIXELS, height: IQDB_NUM_PIXELS, size: :force)
    VipsCommand.read_v(thumbnail.path)
  rescue VipsCommand::Error => e
    Rails.logger.error "Failed to generate thumbnail for #{file_path}: #{e.message}"
    nil
  ensure
    thumbnail&.close!
  end

  def get_channels_data(thumbnail)
    r = []
    g = []
    b = []
    bands = thumbnail[:bands]
    is_grayscale = bands < 3
    has_alpha = [2, 4].include?(bands)
    bg = background_rgb
    thumbnail[:pixels].each_byte.each_slice(bands) do |pixel|
      red = pixel[0]
      green = is_grayscale ? pixel[0] : pixel[1]
      blue = is_grayscale ? pixel[0] : pixel[2]
      if has_alpha
        # Flatten onto the background the indexed previews were saved with.
        alpha = pixel[bands - 1]
        red = blend(red, bg[0], alpha)
        green = blend(green, bg[1], alpha)
        blue = blend(blue, bg[2], alpha)
      end
      r << red
      g << green
      b << blue
    end
    { channels: { r: r, g: g, b: b } }
  end

  def background_rgb
    Danbooru.config.default_bg_color.delete("#").scan(/../).map { |hex| hex.to_i(16) }
  end

  def blend(color, background, alpha)
    ((color * alpha) + (background * (255 - alpha)) + 127) / 255
  end

  def anon_lockdown?
    Cache.redis.exists?(ANON_LOCKDOWN_KEY)
  end

  def check_circuit!
    return unless Cache.redis.exists?(CIRCUIT_OPEN_KEY)
    raise CircuitOpenError, "IQDB is temporarily unavailable. Please try again later."
  end

  # Error circuit breaker
  # Prevents further requests to IQDB if it repeatedly returns errors.

  def record_circuit_outcome
    response = yield
    record_circuit_failure if response.status >= 500
    response
  rescue IqdbProxy::Error
    record_circuit_failure
    raise
  end

  def record_circuit_failure
    count = Cache.redis.eval(INCR_WITH_EXPIRY,
                             keys: [CIRCUIT_FAILURES_KEY],
                             argv: [Danbooru.config.iqdb_circuit_failure_window])
    open_circuit! if count >= Danbooru.config.iqdb_circuit_failure_threshold
  end

  def open_circuit!
    cooldown = Danbooru.config.iqdb_circuit_cooldown
    opened = Cache.redis.set(CIRCUIT_OPEN_KEY, Time.now.to_i, ex: cooldown, nx: true)
    return unless opened

    Cache.redis.del(CIRCUIT_FAILURES_KEY)
    Cache.redis.set(ANON_LOCKDOWN_KEY, Time.now.to_i, ex: Danbooru.config.iqdb_anon_lockdown_duration)
    Rails.logger.warn("IqdbProxy: circuit opened — IQDB is returning errors. Cooldown: #{cooldown}s. Anonymous access locked out for #{Danbooru.config.iqdb_anon_lockdown_duration}s.")
  end

  # Query semaphore
  # Prevents too many concurrent queries to IQDB, which can cause it to become unresponsive.

  def redis_key
    ["iqdb:concurrent", Danbooru.config.server_name].compact.join(":")
  end

  # Atomically decrements the key but floors it at zero.
  # Prevents the counter from going negative when a reset races with an in-flight request.
  DECR_FLOOR_ZERO = <<~LUA
    local v = redis.call('decr', KEYS[1])
    if v < 0 then redis.call('set', KEYS[1], '0') end
    return v
  LUA

  def with_query_semaphore
    count = Cache.redis.incr(redis_key)
    Cache.redis.sadd("iqdb:concurrent:keys", redis_key)

    if count > Danbooru.config.iqdb_max_concurrent_queries
      Cache.redis.eval(DECR_FLOOR_ZERO, keys: [redis_key])
      raise BusyError, "IQDB is temporarily busy. Please try again later."
    end
    begin
      yield
    ensure
      Cache.redis.eval(DECR_FLOOR_ZERO, keys: [redis_key])
    end
  end

  private_class_method :with_query_semaphore
  private_class_method :check_circuit!, :record_circuit_outcome, :record_circuit_failure, :open_circuit!, :check_dimensions!
end
