# frozen_string_literal: true

class ModAction < ApplicationRecord
  belongs_to :creator, class_name: "User"
  before_validation :initialize_creator, on: :create
  validates :creator_id, presence: true

  KnownActions = {
    admin_user_delete: { user_id: :integer },
    artist_delete: { artist_id: :integer, artist_name: :string },
    artist_page_rename: { old_name: :string, new_name: :string },
    artist_page_lock: { artist_page: :string },
    artist_page_unlock: { artist_page: :string },
    artist_user_linked: { artist_page: :string, user_id: :integer },
    artist_user_unlinked: { artist_page: :string, user_id: :integer },
    avoid_posting_create: { id: :integer, artist_name: :string },
    avoid_posting_update: { id: :integer, artist_name: :string, details: :string, old_details: :string, staff_notes: :string, old_staff_notes: :string },
    avoid_posting_delete: { id: :integer, artist_name: :string },
    avoid_posting_undelete: { id: :integer, artist_name: :string },
    avoid_posting_destroy: { id: :integer, artist_name: :string },
    staff_note_create: { id: :integer, user_id: :integer, body: :string },
    staff_note_update: { id: :integer, user_id: :integer, body: :string, old_body: :string },
    staff_note_delete: { id: :integer, user_id: :integer },
    staff_note_undelete: { id: :integer, user_id: :integer },
    blip_destroy: { blip_id: :integer, user_id: :integer },
    blip_delete: { blip_id: :integer, user_id: :integer },
    blip_undelete: { blip_id: :integer, user_id: :integer },
    blip_update: { blip_id: :integer, user_id: :integer },
    comment_delete: { comment_id: :integer, user_id: :integer },
    comment_hide: { comment_id: :integer, user_id: :integer },
    comment_unhide: { comment_id: :integer, user_id: :integer },
    comment_update: { comment_id: :integer, user_id: :integer },
    forum_category_create: { forum_category_id: :integer },
    forum_category_delete: { forum_category_id: :integer },
    forum_category_update: { forum_category_id: :integer },
    forum_post_delete: { forum_post_id: :integer, forum_topic_id: :integer, user_id: :integer },
    forum_post_hide: { forum_post_id: :integer, forum_topic_id: :integer, user_id: :integer },
    forum_post_unhide: { forum_post_id: :integer, forum_topic_id: :integer, user_id: :integer },
    forum_post_update: { forum_post_id: :integer, forum_topic_id: :integer, user_id: :integer },
    forum_topic_delete: { forum_topic_id: :integer, forum_topic_title: :string, user_id: :integer },
    forum_topic_hide: { forum_topic_id: :integer, forum_topic_title: :string, user_id: :integer },
    forum_topic_unhide: { forum_topic_id: :integer, forum_topic_title: :string, user_id: :integer },
    forum_topic_lock: { forum_topic_id: :integer, forum_topic_title: :string, user_id: :integer },
    forum_topic_unlock: { forum_topic_id: :integer, forum_topic_title: :string, user_id: :integer },
    forum_topic_stick: { forum_topic_id: :integer, forum_topic_title: :string, user_id: :integer },
    forum_topic_unstick: { forum_topic_id: :integer, forum_topic_title: :string, user_id: :integer },
    forum_topic_update: {}, # FIXME: this key is never used anywhere
    help_create: { name: :string, wiki_page: :string },
    help_delete: { name: :string, wiki_page: :string },
    help_update: { name: :string, wiki_page: :string },
    ip_ban_create: { ip_addr: :string, reason: :string },
    ip_ban_delete: { ip_addr: :string, reason: :string },
    search_trend_blacklist_create: { tag: :string, reason: :string },
    search_trend_blacklist_update: { tag: :string, reason: :string },
    search_trend_blacklist_delete: { tag: :string, reason: :string },
    search_trend_blacklist_purge: { tag: :string, reason: :string, deleted_count: :integer },
    mascot_create: { id: :integer },
    mascot_update: { id: :integer },
    mascot_delete: { id: :integer },
    staff_file_create: { id: :integer, filename: :string, file_size: :integer, user_id: :integer },
    staff_file_update: { id: :integer, filename: :string, user_id: :integer },
    staff_file_delete: { id: :integer, filename: :string, user_id: :integer },
    pool_delete: { pool_id: :integer, pool_name: :string, user_id: :integer },
    flag_reason_create: { reason: :string, text: :string },
    flag_reason_update: { reason: :string, reason_was: :string, text: :string, text_was: :string },
    flag_reason_delete: { reason: :string },
    report_reason_create: { reason: :string },
    report_reason_delete: { reason: :string, user_id: :integer },
    report_reason_update: { reason: :string, reason_was: :string, description: :string, description_was: :string },
    set_update: { set_id: :integer, user_id: :integer },
    set_delete: { set_id: :integer, user_id: :integer },
    set_change_visibility: { set_id: :integer, user_id: :integer, is_public: :boolean },
    tag_destroy: { name: :string },
    tag_alias_create: { alias_id: :integer, alias_desc: :string },
    tag_alias_update: { alias_id: :integer, alias_desc: :string, change_desc: :string },
    tag_alias_undo: { alias_id: :integer, alias_desc: :string },
    tag_implication_create: { implication_id: :integer, implication_desc: :string },
    tag_implication_update: { implication_id: :integer, implication_desc: :string, change_desc: :string },
    tag_implication_undo: { implication_id: :integer, implication_desc: :string },
    ticket_claim: { ticket_id: :integer },
    ticket_unclaim: { ticket_id: :integer },
    ticket_update: { ticket_id: :integer, status: :string, response: :string, status_was: :string, response_was: :string },
    appeal_claim: { appeal_id: :integer },
    appeal_unclaim: { appeal_id: :integer },
    appeal_update: { appeal_id: :integer, status: :string, response: :string, status_was: :string, response_was: :string },
    upload_whitelist_create: { domain: :string, path: :string, note: :string, hidden: :boolean },
    upload_whitelist_update: { domain: :string, path: :string, note: :string, old_domain: :string, old_path: :string, hidden: :boolean },
    upload_whitelist_delete: { domain: :string, path: :string, note: :string, hidden: :boolean },
    upload_url_rule_create: { label: :string, pattern: :string, replacement: :string, handling: :string, message: :string, enabled: :boolean },
    upload_url_rule_update: { label: :string, pattern: :string, replacement: :string, handling: :string, message: :string, enabled: :boolean, old_label: :string, old_pattern: :string, old_replacement: :string, old_handling: :string },
    upload_url_rule_delete: { label: :string, pattern: :string, replacement: :string, handling: :string, message: :string, enabled: :boolean },
    user_avatar_clear: { user_id: :integer },
    user_profile_clear: { user_id: :integer },
    user_comments_hide: { user_id: :integer },
    user_forum_posts_hide: { user_id: :integer },
    user_blips_delete: { user_id: :integer },
    user_blacklist_changed: { user_id: :integer },
    user_text_change: { user_id: :integer },
    user_custom_title_change: { user_id: :integer, old_custom_title: :string, new_custom_title: :string },
    user_upload_limit_change: { user_id: :integer, old_upload_limit: :integer, new_upload_limit: :integer },
    user_karma_change: { user_id: :integer, old_karma: :integer, new_karma: :integer },
    user_karma_free_toggle: { user_id: :integer, disabled: :boolean },
    user_uploads_toggle: { user_id: :integer, disabled: :boolean },
    user_flags_change: { user_id: :integer, added: :string, removed: :string },
    user_level_change: { user_id: :integer, level: :string, level_was: :string },
    user_name_change: { user_id: :integer },
    totp_reset: { user_id: :integer },
    password_reset: { user_id: :integer, invalidated: :boolean, credentials_revoked: :boolean },
    user_delete: { user_id: :integer },
    user_ban: { user_id: :integer, duration: :integer, reason: :string },
    user_ban_update: { user_id: :integer, ban_id: :integer, expires_at: :datetime, expires_at_was: :datetime, reason: :string, reason_was: :string },
    user_unban: { user_id: :integer },
    user_feedback_create: { user_id: :integer, reason: :string, type: :string, record_id: :integer },
    user_feedback_update: { user_id: :integer, reason: :string, reason_was: :string, type: :string, type_was: :string, record_id: :integer },
    user_feedback_delete: { user_id: :integer, reason: :string, reason_was: :string, type: :string, type_was: :string, record_id: :integer },
    user_feedback_undelete: { user_id: :integer, reason: :string, reason_was: :string, type: :string, type_was: :string, record_id: :integer },
    user_feedback_destroy: { user_id: :integer, reason: :string, type: :string, record_id: :integer },
    user_flush_favorites: { user_id: :integer },
    wiki_page_rename: { new_title: :string, old_title: :string },
    wiki_page_delete: { wiki_page: :string, wiki_page_id: :integer },
    wiki_page_lock: { wiki_page: :string },
    wiki_page_unlock: { wiki_page: :string },
    mass_update: { antecedent: :string, consequent: :string },
    nuke_tag: { tag_name: :string },
    takedown_delete: { takedown_id: :integer },
    takedown_process: { takedown_id: :integer },
    post_version_hide: { version: :integer, post_id: :integer },
    post_version_unhide: { version: :integer, post_id: :integer },
  }.freeze

  ProtectedActionKeys = %w[
    staff_note_create staff_note_update staff_note_delete staff_note_undelete
    staff_file_create staff_file_update staff_file_delete
    ip_ban_create ip_ban_delete
    post_version_hide post_version_unhide
    totp_reset password_reset
    search_trend_blacklist_create search_trend_blacklist_update search_trend_blacklist_delete search_trend_blacklist_purge
  ].freeze

  KnownActionKeys = KnownActions.keys.freeze

  def self.available_action_keys(user = CurrentUser)
    return KnownActionKeys if user.is_staff?

    KnownActionKeys - ProtectedActionKeys.map(&:to_sym)
  end

  module SearchMethods
    def visible(user)
      if user.is_staff?
        all
      else
        where.not(action: ProtectedActionKeys)
      end
    end

    def jsonb_boolean_attribute_matches(attribute, value)
      bool_value = ActiveRecord::Type::Boolean.new.cast(value)

      case bool_value
      when true
        where(Arel.sql("(values ->> '#{attribute}')::BOOLEAN IS TRUE"))
      when false
        where(Arel.sql("(values ->> '#{attribute}')::BOOLEAN IS FALSE"))
      else
        raise ArgumentError, "Value must be truthy or falsy"
      end
    end

    def jsonb_numeric_attribute_matches(attribute, range)
      # Historical rows can hold non-integer strings (e.g. "permanent") under
      # integer-typed JSONB keys; the CASE guard skips the cast for those rows
      # instead of failing the whole query with PG::InvalidTextRepresentation.
      # NUMERIC rather than INTEGER: stored values are unbounded (e.g. a ban
      # duration of -73558515482 days) and would overflow int4.
      # `-{0,1}` rather than `-?` so the regex contains no literal `?`,
      # which ActiveRecord's positional bind logic in `add_range_relation`
      # would otherwise scan as an extra placeholder.
      qualified_column = Arel.sql(
        "CASE WHEN (values ->> '#{attribute}') ~ '^-{0,1}[0-9]+$' " \
        "THEN (values ->> '#{attribute}')::NUMERIC END",
      )
      parsed_range = ParseValue.range(range, :integer)

      add_range_relation(parsed_range, qualified_column)
    end

    def jsonb_text_attribute_matches(attribute, value, convert_to_wildcard: false)
      qualified_column = Arel.sql("values ->> '#{attribute}'")
      value = "*#{value}*" if convert_to_wildcard && value.exclude?("*")

      if value.include?("*")
        where("lower(#{qualified_column}) LIKE :value ESCAPE E'\\\\'", value: value.downcase.to_escaped_for_sql_like)
      else
        tsquery_matches(qualified_column, value)
      end
    end

    # The jsonb value keys +user+ is allowed to filter on for +action+. Mirrors the
    # per-level stripping in #values so that search never exposes a value the viewer
    # cannot already read on the row (E6SEC-501). Where #values narrows per row (e.g.
    # upload_whitelist hides "note" once an entry is hidden), search cannot see the row,
    # so it exposes only the always-public keys.
    def searchable_value_keys(action, user)
      keys = KnownActions[action.to_sym]&.keys&.map(&:to_s) || []
      return keys if user.is_admin?

      case action.to_sym
      when :ip_ban_create, :ip_ban_delete
        []
      when :upload_whitelist_create, :upload_whitelist_update, :upload_whitelist_delete
        keys & %w[hidden]
      when :ticket_update
        user.is_moderator? ? keys : keys & %w[ticket_id]
      when :appeal_update
        user.is_staff? ? keys : keys & %w[appeal_id]
      else
        keys
      end
    end

    def search(params)
      params ||= {}
      q = super
      q = q.where_user(:creator_id, :creator, params)
      q = q.where(action: params[:action]) if params[:action].present?

      if params[:action].present? && KnownActions.key?(params[:action].to_sym)
        field_types = KnownActions[params[:action].to_sym]
        # Only allow filtering on value keys the viewer can actually see. Without this, the
        # jsonb filters act as an oracle: a non-staff user who cannot read a ticket_update
        # response (or a hidden ip_ban reason) could still recover it character by character
        # with a wildcard search (E6SEC-501). Kept in lockstep with #values.
        searchable = searchable_value_keys(params[:action], CurrentUser.user)
        valid_params = params.slice(*(field_types.keys.map(&:to_s) & searchable))

        field_types.each do |key, type|
          next unless searchable.include?(key.to_s)
          next if valid_params[key.to_s].blank?

          case type
          when :integer, :datetime
            q = q.jsonb_numeric_attribute_matches(key, valid_params[key.to_s])
          when :boolean
            q = q.jsonb_boolean_attribute_matches(key, valid_params[key.to_s])
          when :string
            if valid_params[key.to_s].include?("*")
              q = q.jsonb_text_attribute_matches(key, valid_params[key.to_s], convert_to_wildcard: true)
            else
              q = q.jsonb_text_attribute_matches(key, valid_params[key.to_s])
            end
          end
        end
      end

      q.apply_basic_order(params)
    end
  end

  def can_view?(user)
    if user.is_staff?
      true
    else
      ProtectedActionKeys.exclude?(action)
    end
  end

  def values
    original_values = self[:values] || {}
    return {} unless original_values.is_a?(Hash)

    if CurrentUser.is_admin?
      original_values
    else
      valid_keys = KnownActions[action.to_sym]&.keys&.map(&:to_s) || []
      sanitized_values = original_values.slice(*valid_keys)

      if %i[ip_ban_create ip_ban_delete].include?(action.to_sym)
        sanitized_values = sanitized_values.slice([])
      end

      if %i[upload_whitelist_create upload_whitelist_update upload_whitelist_delete].include?(action.to_sym)
        if sanitized_values["hidden"]
          sanitized_values = sanitized_values.slice("hidden")
        else
          sanitized_values = sanitized_values.slice("hidden", "note")
        end
      end

      if !CurrentUser.is_moderator? && %i[ticket_update].include?(action.to_sym)
        sanitized_values = sanitized_values.slice("ticket_id")
      end

      if !CurrentUser.is_staff? && %i[appeal_update].include?(action.to_sym)
        sanitized_values = sanitized_values.slice("appeal_id")
      end

      sanitized_values
    end
  end

  def hidden_attributes
    super + %i[values values_old]
  end

  def method_attributes
    super + [:values]
  end

  def self.log(cat = :other, details = {})
    create(action: cat.to_s, values: details)
  end

  def initialize_creator
    self.creator_id = CurrentUser.id
  end

  extend SearchMethods
end
