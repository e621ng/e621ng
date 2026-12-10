# frozen_string_literal: true

module Danbooru
  class Configuration
    # The version of this Danbooru.
    def version
      "2.1.0"
    end

    # The name of this Danbooru.
    def app_name
      "e621"
    end

    def server_name
      nil
    end

    def description
      "The Tasty Furry Site"
    end

    def domain
      "e621.net"
    end

    # Force rating:s on this version of the site.
    def safe_mode?
      false
    end

    # The canonical hostname of the site.
    def hostname
      "localhost:3000"
    end

    # The site served when a request matches no profile in `site_profiles`.
    def primary_site
      "e621"
    end

    # Other sites served by this deployment, selected per request by the
    # load balancer's X-E6-Site header or the Host (doc 38). Example:
    #   {
    #     "e926" => {
    #       hosts: %w[e926.net www.e926.net],
    #       safe_mode: true,
    #       overrides: { app_name: "e926", hostname: "e926.net", ... },
    #     },
    #     "mlp" => {
    #       hosts: %w[mlp.example],
    #       safe_mode: false,
    #       required_tags: %w[my_little_pony], # posts are locked to these tags
    #       overrides: { ... },
    #     },
    #   }
    # Override keys are limited to EnvironmentConfiguration::SITE_SCOPED.
    def site_profiles
      {}
    end

    # Default theme settings for visitors who haven't picked their own.
    # Keys: :main, :extra, :logo. Values must be listed in the matching
    # entry's "options" in app/javascript/src/js/utility/storage/early_settings.json.
    # Unset keys keep the defaults from that file. Site-scoped.
    #   { main: "pony", extra: "none", logo: "default" }
    def theme_defaults
      {}
    end

    # Base URL for stored files. nil keeps the StorageManager default.
    def storage_base_url
      nil
    end

    # Contact email address of the admin.
    # Goes through Danbooru.config so that site overrides of `domain` apply.
    def contact_email
      "management@#{Danbooru.config.domain}"
    end

    def takedown_email
      "takedowns@#{Danbooru.config.domain}"
    end

    # Pending takedowns untouched for this long are marked inactive by DailyPruneJob.
    def takedown_inactive_after
      45.days
    end

    # System actions, such as sending automated dmails, will be performed with
    # this account. This account must have Moderator privileges.
    #
    # Run `rake db:seed` to create this account if it doesn't already exist in your install.
    def system_user
      "auto_moderator"
    end

    # Canonical ID of the system account. When set, the account is resolved by primary key, so its
    # display name can be changed freely. If absent, falls back to using the `system_user` value.
    def system_user_id
      nil
    end

    def source_code_url
      "https://github.com/e621ng/glutamate"
    end

    # Stripped of any special characters.
    def safe_app_name
      app_name.gsub(/[^a-zA-Z0-9_-]/, "_")
    end

    # The default name to use for anyone who isn't logged in.
    def default_guest_name
      "Anonymous"
    end

    # Whether the daily database exports are enabled. Hidden from the site map if false.
    def db_export_enabled?
      false
    end

    def default_favorite_limit
      100_000
    end

    # Set the default level, permissions, and other settings for new users here.
    def customize_new_user(user)
      user.blacklisted_tags = default_blacklist.join("\n")
      user.comment_threshold = -10
      user.enable_auto_complete = true
      user.enable_keyboard_navigation = true
      user.per_page = records_per_page
      user.show_post_statistics = true
    end

    def default_blacklist
      []
    end

    # Autocomplete results matching these regular expressions will not be displayed.
    def default_autocomplete_blacklist
      []
    end

    def safeblocked_tags
      []
    end

    # This allows using statically linked copies of ffmpeg in non default locations. Not universally supported across
    # the codebase at this time.
    def ffmpeg_path
      "/usr/bin/ffmpeg"
    end

    def ffprobe_path
      "/usr/bin/ffprobe"
    end

    # libvips command-line tools (vips-tools package); see VipsCommand.
    def vips_path
      "/usr/bin/vips"
    end

    def vipsheader_path
      "/usr/bin/vipsheader"
    end

    # Peak level (dBFS) a video's audio must exceed to count as having sound.
    # Digital silence measures -91 dB; dithered or near-silent tracks sit below -60.
    def sound_detection_threshold_db
      -60
    end

    def default_bg_color
      "152f56"
    end

    # Thumbnail size
    def small_image_width
      256
    end

    # All uploads must match this value in both dimensions.
    def min_image_width
      256
    end

    def webp_previews_enabled?
      true
    end

    # Large resize image width. Set to nil to disable.
    def large_image_width
      850
    end

    def large_image_prefix
      ""
    end

    def protected_path_prefix
      "deleted"
    end

    def protected_file_secret
      "abc123"
    end

    def replacement_path_prefix
      "replacements"
    end

    def replacement_file_secret
      "abc123"
    end

    def staff_file_path_prefix
      "staff_files"
    end

    def staff_file_secret
      "abc123"
    end

    # Maximum size of a file uploaded to the staff file store.
    def staff_file_max_size
      100.megabytes
    end

    # File extensions staff are allowed to upload to the staff file store.
    def staff_file_allowed_extensions
      %w[jpg png gif webp mp4 webm txt log csv json zip 7z]
    end

    def deleted_preview_url
      "/images/deleted-preview.png"
    end

    # When calculating statistics based on the posts table, gather this many posts to sample from.
    def post_sample_size
      300
    end

    # List of memcached servers
    def memcached_servers
      %w[127.0.0.1:11211]
    end

    def alias_implication_forum_category
      1
    end

    # After a post receives this many comments, new comments will no longer bump the post in comment/index.
    def comment_threshold
      40
    end

    def disable_throttles?
      false
    end

    def disable_age_checks?
      false
    end

    def disable_cache_store?
      false
    end

    # Members cannot post more than X comments in an hour.
    def member_comment_limit
      15
    end

    def comment_vote_limit
      10
    end

    def post_vote_limit
      3_000
    end

    def dmail_minute_limit
      1
    end

    def dmail_limit
      10
    end

    def dmail_day_limit
      50
    end

    def tag_suggestion_limit
      15
    end

    def forum_vote_limit
      50
    end

    # Blips created in the last hour
    def blip_limit
      25
    end

    # Artists creator or edited in the last hour
    def artist_edit_limit
      25
    end

    # Wiki pages created or edited in the last hour
    def wiki_edit_limit
      60
    end

    # Notes applied to posts edited or created in the last hour
    def note_edit_limit
      50
    end

    # Pools created in the last hour
    def pool_limit
      5
    end

    # Pools created or edited in the last hour
    def pool_edit_limit
      10
    end

    # Pools that you can edit the posts for in the last hour
    def pool_post_edit_limit
      30
    end

    # Members cannot create more than X post versions in an hour.
    def post_edit_limit
      150
    end

    def post_flag_limit
      20
    end

    # Pending posts older than this period are deleted automatically.
    def unapproved_post_deletion_window
      30.days
    end

    # Uploads older than this window are pruned during maintenance.
    def upload_deletion_window
      1.week
    end

    # SearchTrend records older than the current day with fewer than this many hits will be pruned during maintenance.
    def search_trend_minimum_count
      100
    end

    # Flat limit that applies to all users, regardless of level
    def hourly_upload_limit
      30
    end

    def upload_karma_l1_threshold
      100
    end

    def upload_karma_l10_threshold
      10_000
    end

    # User bypasses the approval queue once they reach this upload karma level. Set to nil to disable.
    def upload_karma_free_threshold
      1
    end

    # Base number of concurrent queued uploads a below-threshold user may have.
    def upload_slots_base
      10
    end

    def ticket_hourly_limit
      5
    end

    def ticket_daily_limit
      15
    end

    def ticket_active_limit
      30
    end

    # Members cannot change the category of pools with more than this many posts.
    def pool_category_change_limit
      30
    end

    def post_replacement_per_day_limit
      2
    end

    def post_replacement_per_post_limit
      3
    end

    def remember_key
      "abc123"
    end

    # Encrypts TOTP secrets at rest. Must be a 64-character hex string (32 bytes once
    # unpacked); generate with `SecureRandom.hex(32)` and override in production BEFORE
    # deploying 2FA — enrolled secrets cannot be recovered if this key changes.
    def totp_encryption_key
      raise "Danbooru.config.totp_encryption_key is not set" if Rails.env.production?
      "0" * 64
    end

    # Issuer label shown in authenticator apps.
    def totp_issuer
      Danbooru.config.app_name
    end

    def require_totp_for_staff?
      false
    end

    def tag_type_change_cutoff
      100
    end

    def invalid_tag_name
      "invalid_tag"
    end

    # Postgres statement timeout (ms) for web requests and the console.
    # Slow paths raise it explicitly with with_timeout / without_timeout.
    def statement_timeout
      5_000
    end

    # Postgres statement timeout (ms) for Sidekiq jobs.
    def job_statement_timeout
      10_000
    end

    # Users cannot search for more than X regular tags at a time.
    def tag_query_limit
      40
    end

    # Maximum saved searches per user.
    def saved_search_limit
      250
    end

    # Maximum saved searches with tracking enabled per user; bounds badge-refresh cost.
    def tracked_saved_search_limit
      50
    end

    # Maximum tags a user can subscribe to. Evaluated as one `terms` clause, so cost scales
    # with this rather than with tag_query_limit.
    def tag_subscription_limit
      500
    end

    # How long cached saved-search badge counts stay fresh.
    def saved_search_badge_ttl
      15.minutes
    end

    # Return true if the given tag shouldn't count against the user's tag search limit.
    def is_unlimited_tag?(tag)
      !!(tag =~ /\A(-?status:deleted|rating:s.*|limit:.+)\z/i)
    end

    # After this many pages, the paginator will switch to sequential mode.
    def max_numbered_pages
      750
    end

    def blip_max_size
      1_000
    end

    def comment_max_size
      10_000
    end

    def dmail_max_size
      50_000
    end

    def forum_post_max_size
      50_000
    end

    def note_max_size
      1_000
    end

    def pool_descr_max_size
      10_000
    end

    def post_descr_max_size
      50_000
    end

    def ticket_max_size
      5_000
    end

    def user_about_max_size
      50_000
    end

    def wiki_page_max_size
      250_000
    end

    # Largest body accepted by POST /dtext_preview. Tracks the largest stored DText field.
    def dtext_preview_max_size
      wiki_page_max_size
    end

    def wiki_page_max_featured_posts
      6
    end

    def user_feedback_max_size
      20_000
    end

    def pool_post_limit(_user)
      1_000
    end

    def post_set_post_limit
      10_000
    end

    def user_feedback_expires_after
      6.months
    end

    def discord_site
    end

    def discord_secret
    end

    # Maximum size of an upload. If you change this, you must also change
    # `client_max_body_size` in your nginx.conf.
    def max_file_size
      100.megabytes
    end

    def max_file_sizes
      {
        "jpg" => 100.megabytes,
        "png" => 100.megabytes,
        "gif" => 20.megabytes,
        "webm" => 100.megabytes,
        "mp4" => 100.megabytes,
        "webp" => 100.megabytes,
      }
    end

    def max_apng_file_size
      20.megabytes
    end

    # Measured in seconds
    def max_video_duration
      3600
    end

    # Maximum resolution (width * height) of an upload. Default: 441 megapixels (21000x21000 pixels).
    def max_image_resolution
      15_000 * 15_000
    end

    # Maximum width of an upload.
    def max_image_width
      15_000
    end

    # Maximum height of an upload.
    def max_image_height
      15_000
    end

    def max_tags_per_post
      2000
    end

    # Permanently redirect all HTTP requests to HTTPS.
    #
    # https://en.wikipedia.org/wiki/HTTP_Strict_Transport_Security
    # http://api.rubyonrails.org/classes/ActionDispatch/SSL.html
    def ssl_options
      {
        redirect: { exclude: ->(request) { request.subdomain == "insecure" } },
        hsts: {
          expires: 1.year,
          preload: true,
          subdomains: false,
        },
      }
    end

    # The method to use for storing image files.
    def storage_manager
      # Store files on the local filesystem.
      # base_dir - where to store files (default: under public/data)
      # base_url - where to serve files from (default: http://#{hostname}/data)
      # hierarchical: false - store files in a single directory
      # hierarchical: true - store files in a hierarchical directory structure, based on the MD5 hash
      StorageManager::Local.new(
        **{ base_url: Danbooru.config.storage_base_url }.compact,
        base_dir: Rails.public_path.join("data").to_s,
        hierarchical: true,
      )

      # Select the storage method based on the post's id and type (preview, large, or original).
      # StorageManager::Hybrid.new do |id, md5, file_ext, type|
      #   if type.in?([:large, :original]) && id.in?(0..850_000)
      #     StorageManager::Local.new(base_dir: "/path/to/files", hierarchical: true)
      #   else
      #     StorageManager::Local.new(base_dir: "/path/to/files", hierarchical: true)
      #   end
      # end
    end

    # The method to use for backing up image files.
    def backup_storage_manager
      # Don't perform any backups.
      StorageManager::Null.new

      # Backup files to /mnt/backup on the local filesystem.
      # StorageManager::Local.new(base_dir: "/mnt/backup", hierarchical: false)
    end

    # If enabled, users must verify their email addresses.
    def enable_email_verification?
      false
    end

    def enable_signups?
      true
    end

    # Phase 1 of doc 42: cookie logins issued before user_sessions existed are
    # adopted into rows on their next request. Set to false (phase 2, at least
    # 14 days after phase 1 is live) to reject them and stop issuing the old
    # `remember` cookie.
    def accept_legacy_sessions?
      true
    end

    # Whether the OAuth2 / OpenID Connect provider is enabled. Requires a signing key.
    def enable_oauth_provider?
      false
    end

    # e621 Wrapped (year-in-review). Wrapped year Y covers [boundary in Y-1, boundary in Y), UTC.
    def wrapped_period_boundary
      { month: 12, day: 8 }
    end

    # Allow generating a preview report for a Wrapped year that has not ended yet.
    # Previews are never frozen; see WrappedReport.
    def wrapped_early_access?
      false
    end

    # Posts carrying any of these tags are never shown as images in Wrapped, and the tags
    # themselves are left out of its tag lists.
    def wrapped_image_blacklisted_tags
      %w[gore snuff rape young bestiality diaper feces urine fart_fetish politics]
    end

    # # Who can see the provided flag reason, in addition to the flagger/creator (who can always see
    # their own flag note) and staff.
    # ### Returns
    # One of the values from `PostFlag::FLAG_REASON_VISIBILITY_LEVELS`:
    # * `:staff`: No additional viewers beyond staff and the flagger/creator (default)
    # * `:uploader`: Also visible to the post's uploader
    # * `:users`: Also visible to all logged-in users
    # * `:all`: Also visible to everyone (including anonymous users)
    def flag_reason_visibility
      :staff
    end

    def deletion_reasons
      [
        "Inferior version/duplicate of post #%PARENT_ID%",
        "Previously deleted (post #%PARENT_ID%)",
        "Excessive same base image set",
        "Colored base",
        "Advertisement",
        "Underage artist",
        "",
        "Does not meet minimum quality standards (Artistic)",
        "Does not meet minimum quality standards (Resolution)",
        "Does not meet minimum quality standards (Compression)",
        "Does not meet minimum quality standards (Trivial or low quality edit)",
        "Does not meet minimum quality standards (Bad digitization of traditional media)",
        "Does not meet minimum quality standards (%OTHER_ID%)",
        "Broken/corrupted file",
        "JPG resaved as PNG",
        "",
        "Irrelevant to site",
        "Irrelevant to site (Photo)",
        "Irrelevant to site (Human only)",
        "Irrelevant to site (Screencap)",
        "Irrelevant to site (Zero pictured)",
        "Irrelevant to site (AI assisted/generated)",
        "Irrelevant to site (%OTHER_ID%)",
        "Young [[human]]-[[humanoid|like]] character in an explicit situation",
        "",
        "Paysite/commercial content",
        "Trace of another artist's work",
        "Trace of another artist's work (post #%PARENT_ID%)",
        "Takedown #%OTHER_ID%",
        "The artist of this post is on the \"avoid posting list\":/static/avoid_posting",
        "[[conditional_dnp|Conditional DNP]] (Only the artist is allowed to post)",
        "[[conditional_dnp|Conditional DNP]] (%DNP_ID%)",
        "[[conditional_dnp|Conditional DNP]] (%OTHER_ID%)",
      ]
    end

    # Any custom code you want to insert into the default layout without
    # having to modify the templates.
    def custom_html_header_content
      nil
    end

    # Name of the default home page shown at /help.
    # This should correspond to the `name` field of a HelpPage record.
    def help_landing_page
      "about"
    end

    def flag_notice_wiki_page
      "help:flag_notice"
    end

    def replacement_notice_wiki_page
      "help:replacement_notice"
    end

    # The template for the auto-dispatched notification DMail to uploaders of post auto-deletion.
    # Replaces the following strings with their values:
    # * `%POST_ID%`: The id of the deleted post
    # * `%DELETION_ID%`: The id of the post deletion (used for the appeal link)
    # * `%UPLOADER_ID%`: The id of the uploader
    #
    # ## Example Value
    # ```ruby
    # {
    #     title: "Post #%POST_ID% has been deleted",
    #     body: "Post #%POST_ID% has been automatically deleted, as it has not been approved within #{unapproved_post_deletion_window.inspect}.\n\nThis is a courtesy notification; you don't need to take further action if you don't want to. If you would like to request this post to be reviewed, you can ask one of \"our janitors\":[/users?commit=Search&search%5Blevel%5D=#{UserLevel::JANITOR}].\n\nYou can see a list of your deleted posts \"here\":[/post_deletions?search%5Buploader_id%5D=%UPLOADER_ID%]; you can access this at any time by going to \"your profile page\":[/users/%UPLOADER_ID%] & selecting the `deleted` tab on the `Upload` pane, or you can search {{user:!%UPLOADER_ID% status:deleted}}.",
    #   }
    # ```
    def post_pruned_dmail_template
    end

    # Strings used as templates for the optional notification DMail to uploaders on post deletion.
    # Replaces the following strings with their values:
    # * `%POST_ID%`: The id of the deleted post
    # * `%DELETION_ID%`: The id of the post deletion (used for the appeal link)
    # * `%STAFF_NAME%`: The name of the deleting staff member
    # * `%STAFF_ID%`: The id of the deleting staff member
    # * `%UPLOADER_ID%`: The id of the uploader
    # * `%REASON%`: The deletion reason
    def post_deletion_dmail_templates
      {
        default: {
          title: "Post #%POST_ID% has been deleted",
          body: "Post #%POST_ID% was deleted by \"%STAFF_NAME%\":[/users/%STAFF_ID%] for the following reason(s):
[quote]
%REASON%
[/quote]

This is a courtesy notification; you don't need to take further action if you don't want to.

If you would like to contest the deletion, click \"this link\":[/appeals/new?disp_id=%DELETION_ID%&qtype=post_deletion].

You can see a list of your deleted posts \"here\":[/post_deletions?search%5Buploader_id%5D=%UPLOADER_ID%]; you can access this at any time by going to \"your profile page\":[/users/%UPLOADER_ID%] & selecting the `deleted` tab on the `Upload` pane, or you can search {{user:!%UPLOADER_ID% status:deleted}}.",
        },
        DNP: {
          title: "Post #%POST_ID% has been deleted",
          body: "Post #%POST_ID% was deleted by \"%STAFF_NAME%\":[/users/%STAFF_ID%] for the following reason(s):
[quote]
%REASON%
[/quote]

DNP content like this is not allowed on this site without receiving preemptive and direct permission from the artist. If you have such permission (or are the artist), you may \"DMail %STAFF_NAME%\":[/dmails/new?dmail%5Bto_id%5D=%STAFF_ID%&dmail%5Btitle%5D=Appeal%3A+Permission+to+post+%23%POST_ID%] to discuss restoring the post.

Please note that repeatedly uploading DNP material without permission can & will result in any or all of the following:
* Receiving records
* Losing uploading privileges (temporarily or permanently)
* Site bans (temporary & permanent)

You can see a list of your deleted posts \"here\":[/post_deletions?search%5Buploader_id%5D=%UPLOADER_ID%]; you can access this at any time by going to \"your profile page\":[/users/%UPLOADER_ID%] & selecting the `deleted` tab on the `Upload` pane, or you can search {{user:!%UPLOADER_ID% status:deleted}}.",
        },
      }
    end

    # If true, the post deletion DMail will be enabled by default.
    def enable_post_deletion_dmail
      false
    end

    # The number of records displayed per page. Posts use `user.per_page` which is configurable by the user
    def records_per_page
      75
    end

    # The hard upper bound for the `limit` parameter and the user's `per_page` setting.
    # Also caps list-style search params like `id:1,2,3` or `?search[id]=1,2,3`.
    def max_per_page
      320
    end

    def is_post_restricted?(_post)
      false
    end

    # TODO: Investigate what this does and where it is used.
    def is_user_restricted?(user)
      !user.is_privileged?
    end

    def can_user_see_post?(user, post)
      return false if post.is_deleted? && !user.is_staff?
      !(is_user_restricted?(user) && is_post_restricted?(post))
    end

    def user_needs_login_for_post?(post)
      return true if post.tag_array.include?("young") && post.rating != "s"
      false
    end

    def select_posts_visible_to_user(user, posts)
      posts.select { |x| can_user_see_post?(user, x) }
    end

    def enable_dimension_autotagging?
      true
    end

    # Open a ticket against members whose manual tag edit guts a post.
    # Triggers when more than tag_vandalism_removal_ratio of the tags are removed,
    # or fewer than tag_vandalism_min_tags remain. Posts that started below the minimum are ignored.
    def tag_vandalism_check_enabled?
      true
    end

    def tag_vandalism_min_tags
      5
    end

    def tag_vandalism_removal_ratio
      0.75
    end

    # The default headers to be sent with outgoing http requests. Some external
    # services will fail if you don't set a valid User-Agent.
    def http_headers
      {
        user_agent: "#{safe_app_name}/#{version}",
      }
    end

    # https://lostisland.github.io/faraday/#/customization/connection-options
    def faraday_options
      {
        request: {
          timeout: 10,
          open_timeout: 10,
        },
        headers: http_headers,
      }
    end

    # The iptoasn.com dataset used to resolve IP addresses to ASNs on the admin IP search page.
    def ip_to_asn_data_url
      "https://iptoasn.com/data/ip2asn-combined.tsv.gz"
    end

    # you should override this
    def email_key
      "zDMSATq0W3hmA5p3rKTgD"
    end

    def mailgun_api_key
      ""
    end

    def mailgun_domain
      ""
    end

    def mailgun_api_host
      nil
    end

    def mail_from_addr
      "E621.net <noreply@e621.net>"
    end

    # disable this for tests
    def enable_sock_puppet_validation?
      true
    end

    # Kill switch for the per-request IP tracking that feeds the alt-account
    # finder (UserIpTracker). Turning this off stops the write path without a
    # revert deploy; existing rows are untouched.
    def enable_user_ip_tracking?
      true
    end

    # Rows in user_ip_addresses unseen for this long are pruned daily. Also the
    # window the one-time backfill imports from. The sole expiry mechanism for
    # that table (account deletion deliberately leaves rows behind).
    def user_ip_retention_period
      2.years
    end

    # UserAltFinder tuning. These are informed starting values and MUST be
    # validated/tuned against the real aggregate table before moderators rely
    # on the scores.
    #
    # Exact IPs shared by more distinct users than this are dropped as
    # institutional/CGNAT noise before joining; likewise subnets past
    # alt_finder_max_users_per_subnet.
    def alt_finder_max_users_per_ip
      50
    end

    def alt_finder_max_users_per_subnet
      200
    end

    # Relative weight of each kind of shared value. An IPv6 /64 is delegated
    # per-customer (near-exact signal); an IPv4 /24 is a whole ISP neighborhood
    # (should only ever nudge a score).
    def alt_finder_weight_exact
      1.0
    end

    def alt_finder_weight_subnet_v6
      0.8
    end

    def alt_finder_weight_subnet_v4
      0.2
    end

    # Half-life (in days) of the proximity decay applied to the gap between the
    # two users' usage windows on a shared value. Concurrent use scores full.
    def alt_finder_proximity_half_life_days
      120
    end

    # Raw score that maps to a displayed 100 (values above saturate at 100).
    # Mirrors the validated prototype (script/alt_finder_prototype.rb): strong
    # real alts land ~82-85. The handoff bonus is scaled by the triggering IP's
    # quality and capped at the organic evidence, so it at most doubles a score.
    def alt_finder_score_saturation
      2.0
    end

    # Cap on how many of the target's most-recently-seen IPs are considered,
    # and how many candidates advance to the (per-candidate) shortlist pass.
    def alt_finder_target_ip_cap
      500
    end

    def alt_finder_candidate_cap
      50
    end

    def iqdb_server
    end

    # Bearer token for authenticating with the ERIS server. `nil` disables authentication.
    def iqdb_secret
      nil
    end

    def iqdb_read_timeout
      5
    end

    # This should be set to a value lower than half of the total number of pitchfork workers.
    def iqdb_max_concurrent_queries
      20
    end

    def iqdb_circuit_failure_threshold
      10
    end

    def iqdb_circuit_failure_window
      60
    end

    def iqdb_circuit_cooldown
      30
    end

    def iqdb_anon_lockdown_duration
      3600
    end

    def opensearch_host
    end

    # Use Cloudflare Turnstile on the signup page to protect against spambots creating new accounts.
    # https://developers.cloudflare.com/turnstile/
    def enable_turnstile?
      Rails.env.production? && Danbooru.config.turnstile_site_key.present? && Danbooru.config.turnstile_secret_key.present?
    end

    def turnstile_site_key
    end

    def turnstile_secret_key
    end

    def enable_image_cropping?
      true
    end

    def redis_url
    end

    def bypass_upload_whitelist?(user)
      user.is_admin?
    end

    def ads_enabled?
      false
    end

    # These tags will be sent to the revive server to do filtering on
    def ads_keyword_tags
      []
    end

    def ads_config
      {
        revive: {
          domain: "rv.e621.net",
          id: nil,
        },
        areas: {
          top: {
            desktop: { zone: nil },
            mobile: { zone: nil },
          },
          bottom: {
            desktop: { zone: nil },
            mobile: { zone: nil },
          },
          side: {
            orientation: :vertical,
            desktop: { zone: nil },
            mobile: { zone: nil },
          },
          popular: {
            desktop: { zone: nil },
            mobile: { zone: nil },
          },
        },
      }
    end

    # Additional video samples will be generated in these dimensions if it makes sense to do so
    # They will be available as additional scale options on applicable posts in the order they appear here
    def video_rescales
      { "720p" => [1280, 720], "480p" => [640, 480] }
    end

    # Threshold at which an alternate version of the original video will be generated
    # The new video will have this value as its smallest dimension.
    def video_variant
      1080
    end

    # Additional video samples will be generated in these dimensions if it makes sense to do so.
    # They will be available as additional scale options on applicable posts in the order they appear here.
    def video_samples
      {
        "720p": {
          clamp: 720,
          maxrate: 1,
          bufsize: 2,
        },
        "480p": {
          clamp: 480,
          maxrate: 1,
          bufsize: 2,
        },
      }
    end

    def image_rescales
      []
    end

    def enable_visitor_metrics?
      false
    end

    def visitor_metrics_events
      {
        recommendation: false,
        search_trend: false,
        subscription_click: false,
      }
    end

    def analytics_client_id
      nil
    end

    # Server-side OpenPanel events. Needs a separate "server" client, since those require a secret.
    def openpanel_api_url
      "https://op.dragonfru.it/api"
    end

    def openpanel_server_client_id
      nil
    end

    def openpanel_server_client_secret
      nil
    end

    def fsc_modal_enabled?
      false
    end

    # ISO 3166-1 alpha-2 codes, as provided by Cloudflare's CF-IPCountry header.
    # Visitors from these countries are shown the region notice modal.
    def region_notice_countries
      %w[GB]
    end

    def janitor_reports_discord_webhook_url
      nil
    end

    def moderator_stats_discord_webhook_url
      nil
    end

    def aibur_stats_discord_webhook_url
      nil
    end

    def post_recommendations_enabled?
      {
        artist: true,
        tags: true,
      }
    end

    def automated_tag_notices
      values = {
        thumbnail: "This tag is added automatically when the content is smaller than 250 pixels in width and height.",
        low_res: "This tag is added automatically when the content has a resolution lower than 500x500 pixels.",
        hi_res: "This tag is added automatically when the content has a width over 1600 pixels or height over 1200 pixels.",
        absurd_res: "This tag is added automatically when the content has a width over 3200 pixels or height over 2400 pixels.",
        superabsurd_res: "This tag is added automatically when the content has a resolution over 10000x10000 pixels.",

        wide_image: "This tag is added automatically when the content is wider than 1024 pixels and the aspect ratio is wider than 4:1.",
        tall_image: "This tag is added automatically when the content is taller than 1024 pixels and the aspect ratio is taller than 1:4.",
        long_image: "This tag is added automatically when the content is larger than 1024 pixels and the aspect ratio is larger than 4:1.",

        huge_filesize: "This tag is added automatically when the content has a file size larger than 30 megabytes.",
        long_playtime: "This tag is added automatically when the content has a video longer than 30 seconds.",
        short_playtime: "This tag is added automatically when the content has a video shorter than 30 seconds.",

        video: "This tag is added automatically to posts containing videos.",
        flash: "This tag is added automatically to posts containing Flash files.",
        sound: "This tag is added automatically to video posts containing any sound.",

        animated: "This tag is added automatically to posts containing animated images.",
        animated_gif: "This tag is added automatically to posts containing animated GIFs.",
        animated_png: "This tag is added automatically to posts containing animated PNGs.",
        animated_webp: "This tag is added automatically to posts containing animated WebPs.",
      }.stringify_keys

      FileMethods::FILE_TYPE.each_value do |file_type|
        values[file_type] = "This tag does not exist. Searching for it is equivalent to {{type:#{file_type}}}."
      end

      values
    end
  end

  class EnvironmentConfiguration
    class ValidationError < StandardError; end

    # Config values a site profile may override per request (doc 38).
    # Never add a secret here: secrets are shared by every site.
    SITE_SCOPED = Set[:app_name, :hostname, :domain, :description, :ads_config, :storage_base_url, :analytics_client_id, :theme_defaults].freeze
    SITE_ID_FORMAT = /\A[a-z0-9_-]+\z/
    # A normalized tag name: no metatag shape, no leading -/~, no wildcards or whitespace.
    # Tag model rules can't be used here (validate! runs at boot).
    REQUIRED_TAG_FORMAT = /\A[^\s*,#%:~-][^\s*,#%:]*\z/
    # Shared with ThemeHelper and the frontend; read here because validate! runs at boot.
    EARLY_SETTINGS_PATH = File.expand_path("../app/javascript/src/js/utility/storage/early_settings.json", __dir__)
    # theme_defaults keys → early_settings.json entries
    THEME_DEFAULT_ENTRIES = { main: %w[Theme Main], extra: %w[Theme Extra], logo: %w[Theme Logo] }.freeze

    def custom_configuration
      @custom_configuration ||= CustomConfiguration.new
    end

    if Rails.env.test?
      attr_writer :custom_configuration
    end

    def env_to_boolean(method, var)
      is_boolean = method.to_s.end_with? "?"
      return true if is_boolean && var.truthy?
      return false if is_boolean && var.falsy?
      var
    end

    def method_missing(method, *) # rubocop:disable Style/MissingRespondToMissing
      if SITE_SCOPED.include?(method)
        # Read RequestStore directly: this file loads before app autoloading
        overrides = RequestStore.store[:current_site]&.overrides
        return overrides[method] if overrides&.key?(method)
      end

      config_value(method, *)
    end

    # The value for the primary site, ignoring the current site's overrides.
    def primary_value(method, *)
      config_value(method, *)
    end

    def validate!
      l1 = upload_karma_l1_threshold
      l10 = upload_karma_l10_threshold
      free = upload_karma_free_threshold

      raise ValidationError, "upload_karma_l1_threshold must be positive" unless l1 > 0
      raise ValidationError, "upload_karma_l10_threshold must be positive" unless l10 > 0
      raise ValidationError, "upload_karma_l1_threshold must be less than upload_karma_l10_threshold" unless l1 < l10
      unless free.nil? || (free >= 1 && free <= 10)
        raise ValidationError, "upload_karma_free_threshold must be either nil, or an integer between 1 and 10"
      end

      validate_theme_defaults!(primary_value(:theme_defaults), "theme_defaults")
      validate_site_profiles!
    end

    private

    def config_value(method, *)
      var = ENV.fetch("DANBOORU_#{method.to_s.upcase.chomp('?')}", nil)

      if var.present?
        env_to_boolean(method, var)
      else
        custom_configuration.send(method, *)
      end
    end

    def validate_profile_overrides!(id, overrides)
      raise ValidationError, "site_profiles: #{id} overrides must be a Hash" unless overrides.is_a?(Hash)
      unknown = overrides.keys.reject { |key| SITE_SCOPED.include?(key) }
      raise ValidationError, "site_profiles: #{id} cannot override #{unknown.join(', ')}" if unknown.any?
      validate_theme_defaults!(overrides[:theme_defaults], "site_profiles: #{id} theme_defaults") if overrides.key?(:theme_defaults)
    end

    def validate_theme_defaults!(defaults, label)
      raise ValidationError, "#{label} must be a Hash" unless defaults.is_a?(Hash)

      unknown = defaults.keys - THEME_DEFAULT_ENTRIES.keys
      raise ValidationError, "#{label}: unknown keys #{unknown.join(', ')}" if unknown.any?
      return if defaults.empty?

      early = JSON.parse(File.read(EARLY_SETTINGS_PATH))
      defaults.each do |key, value|
        options = early.dig(*THEME_DEFAULT_ENTRIES[key], "options")
        raise ValidationError, "#{label}: #{key} must be one of #{options.join(', ')}" unless options.include?(value)
      end
    end

    def validate_site_profiles!
      profiles = site_profiles
      raise ValidationError, "site_profiles must be a Hash" unless profiles.is_a?(Hash)

      primary_host = primary_value(:hostname).to_s.downcase
      seen_hosts = {}

      profiles.each do |id, profile|
        unless id.is_a?(String) && id.match?(SITE_ID_FORMAT)
          raise ValidationError, "site_profiles: invalid site id #{id.inspect}"
        end
        raise ValidationError, "site_profiles: #{id} is the primary site" if id == primary_site
        raise ValidationError, "site_profiles: #{id} must be a Hash" unless profile.is_a?(Hash)

        hosts = profile[:hosts]
        unless hosts.is_a?(Array) && hosts.any? && hosts.all? { |h| h.is_a?(String) && h == h.downcase }
          raise ValidationError, "site_profiles: #{id} hosts must be a non-empty array of lowercase strings"
        end
        hosts.each do |host|
          raise ValidationError, "site_profiles: #{id} claims the primary hostname #{host}" if host == primary_host
          raise ValidationError, "site_profiles: #{host} is claimed by #{seen_hosts[host]} and #{id}" if seen_hosts.key?(host)
          seen_hosts[host] = id
        end

        unless [true, false].include?(profile[:safe_mode])
          raise ValidationError, "site_profiles: #{id} safe_mode must be true or false"
        end

        required_tags = profile.fetch(:required_tags, [])
        unless required_tags.is_a?(Array) && required_tags.all? { |t| t.is_a?(String) && t == t.downcase && t.match?(REQUIRED_TAG_FORMAT) }
          raise ValidationError, "site_profiles: #{id} required_tags must be an array of normalized tag names"
        end

        validate_profile_overrides!(id, profile.fetch(:overrides, {}))
      end

      # The managed config (doc 39) lists its secrets; none may be site-scoped
      return unless CustomConfiguration.const_defined?(:SECRET_KEYS, false)
      clash = CustomConfiguration::SECRET_KEYS.map(&:to_sym).select { |key| SITE_SCOPED.include?(key) }
      raise ValidationError, "SITE_SCOPED includes secrets: #{clash.join(', ')}" if clash.any?
    end
  end

  def config
    @config ||= EnvironmentConfiguration.new
  end

  module_function :config

  if Rails.env.test?
    attr_writer :config

    module_function :config=
  end
end
