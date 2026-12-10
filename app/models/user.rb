# frozen_string_literal: true

require "zxcvbn"
require "mail"

class User < ApplicationRecord
  class Error < Exception; end

  class PrivilegeError < Exception
    attr_accessor :message

    def initialize(msg = nil)
      @message = "Access Denied: #{msg}" if msg
    end
  end

  # ================================================================================================#
  # UNDER NO CIRCUMSTANCES should new boolean attributes be added or removed from the middle of the #
  # list. Deprecated / unused bitflags should be prefixed with an underscore, and left in place.    #
  #                                                                                                 #
  # When deprecating a flag, make sure to run 138_zero_deprecated_user_bitflags.rb to clear them.   #
  # Note: As of 2026-08-05, all currently deprecated flags were removed from users in production.   #
  # ================================================================================================#

  # ================================================================================================#
  # The following flags have corresponding database indexes:                                        #
  # * can_approve_posts                                                                             #
  # * can_upload_free                                                                               #
  # ================================================================================================#

  # ================================================================================================#
  # Renaming history (in order):                                                                    #
  # * _has_mail -> forum_notification_dot                                                           #
  # * _no_feedback -> no_uploading                                                                  #
  # * _is_banned -> tag_warden                                                                      #
  # * _disable_post_tooltips -> no_karma_free                                                       #
  # * _can_upload_free -> can_upload_free (reinstated, same meaning)                                #
  # * _has_saved_searches -> has_tracked_saved_searches                                             #
  # ================================================================================================#

  BOOLEAN_ATTRIBUTES = %w[
    raised_favorite_limit
    totp_enabled
    blacklist_users
    description_collapsed_initially
    hide_comments
    show_hidden_comments
    show_post_statistics
    tag_warden
    forum_notification_dot
    receive_email_notifications
    enable_keyboard_navigation
    enable_privacy_mode
    _style_usernames
    enable_auto_complete
    has_tracked_saved_searches
    can_approve_posts
    can_upload_free
    _disable_cropped_thumbnails
    _disable_mobile_gestures
    enable_safe_mode
    disable_responsive_mode
    no_karma_free
    no_flagging
    no_uploading
    disable_user_dmails
    enable_compact_uploader
    replacements_beta
    is_bd_staff
    is_bd_auditor
    has_cropped_avatar
    oauth_applications_beta
  ].freeze

  include Danbooru::HasBitFlags
  has_bit_flags BOOLEAN_ATTRIBUTES, field: "bit_prefs"

  # Combined bitmask of every deprecated (underscore-prefixed) boolean attribute.
  # Derived from the naming convention so it stays correct as flags are deprecated.
  def self.deprecated_bit_prefs_mask
    BOOLEAN_ATTRIBUTES.each_with_index.sum do |attr, i|
      attr.start_with?("_") ? (1 << i) : 0
    end
  end

  attr_accessor :password, :old_password, :validate_email_format, :is_admin_edit

  after_initialize :initialize_attributes, if: :new_record?

  before_validation :normalize_email_address, if: :email_changed?
  validates :email, presence: { if: :enable_email_verification? }
  validates :email, uniqueness: { case_sensitive: false, if: :enable_email_verification? }
  validates :email, email_address: true, if: :enable_email_verification?
  validates :email, length: { maximum: 100 }
  validate :validate_email_address_allowed, on: %i[create update], if: ->(rec) { (rec.new_record? && rec.email.present?) || (rec.email.present? && rec.email_changed?) }

  normalizes :profile_about, :profile_artinfo, with: ->(value) { value.gsub("\r\n", "\n") }
  normalizes :blacklisted_tags, with: ->(value) { value.gsub(/\r\n?/, "\n") }
  validates :name, presence: true, if: -> { new_record? || name_changed? } # NOTE: validation order is important here. See UserNameValidator for details.
  validates :name, user_name: true, on: :create
  validates :default_image_size, inclusion: { in: %w[large fit fitv original] }
  validates :per_page, inclusion: { in: 1..Danbooru.config.max_per_page }
  validates :comment_threshold, presence: true
  validates :comment_threshold, numericality: { only_integer: true, less_than: 50_000, greater_than: -50_000 }
  validates :password, length: { minimum: 8, if: ->(rec) { rec.new_record? || rec.password.present? || rec.old_password.present? } }
  validate :password_is_secure, if: ->(rec) { rec.new_record? || rec.password.present? || rec.old_password.present? }
  validates :password, confirmation: true
  validates :password_confirmation, presence: { if: ->(rec) { rec.new_record? || rec.old_password.present? } }
  validate :validate_ip_addr_is_not_banned, on: :create
  validate :validate_sock_puppets, on: :create, if: -> { Danbooru.config.enable_sock_puppet_validation? }
  before_validation :normalize_blacklist
  before_validation :normalize_favorite_tags, if: ->(rec) { rec.favorite_tags_changed? }
  before_validation :staff_cant_disable_dmail
  before_validation :blank_out_nonexistent_avatars
  validates :blacklisted_tags, length: { maximum: 150_000 }
  validate :validate_blacklist_rules, if: ->(rec) { rec.blacklist_rules_changed? || rec.blacklist_rules_assigned? }
  validate :validate_favorite_tags_count
  validates :custom_style, length: { maximum: 500_000 }
  validates :custom_title, length: { maximum: 100 }, allow_blank: true
  validates :profile_about, length: { maximum: Danbooru.config.user_about_max_size }
  validates :profile_artinfo, length: { maximum: Danbooru.config.user_about_max_size }
  validates :time_zone, inclusion: { in: ActiveSupport::TimeZone.all.map(&:name) }
  before_create :encrypt_password_on_create
  # after_create :notify_sock_puppets
  after_create :create_user_status
  before_update :encrypt_password_on_update
  after_update :invalidate_password_reset_nonces,
               if: -> { saved_change_to_bcrypt_password_hash? || saved_change_to_email? }
  after_update :revoke_sessions_on_credential_change, if: :saved_change_to_bcrypt_password_hash?
  after_save :update_cache
  after_save :clear_cropped_avatar_on_avatar_change
  after_save :clear_blacklist_rules_assigned

  after_create_commit :enqueue_automod_user_check
  after_update_commit :enqueue_automod_user_update_check,
                      if: -> { saved_change_to_name? || saved_change_to_profile_about? || saved_change_to_profile_artinfo? }

  has_many :api_keys, dependent: :destroy
  has_many :user_sessions, dependent: :destroy
  has_many :oauth_applications, class_name: "Doorkeeper::Application", as: :owner, dependent: :destroy
  has_one :dmail_filter
  has_one :totp, class_name: "UserTotp", dependent: :destroy
  has_one :user_status
  has_one :recent_ban, -> { order("bans.id desc") }, class_name: "Ban"
  has_many :bans, -> { order("bans.id desc") }
  has_many :dmails, -> { order("dmails.id desc") }, foreign_key: "owner_id"
  has_many :favorites, -> { order(id: :desc) }
  has_many :feedback, class_name: "UserFeedback", dependent: :destroy
  has_many :forum_posts, -> { order("forum_posts.created_at, forum_posts.id") }, foreign_key: "creator_id"
  has_many :forum_topic_visits
  has_many :note_versions, foreign_key: "updater_id"
  has_many :posts, foreign_key: "uploader_id"
  has_many :uploads, foreign_key: "uploader_id"
  has_many :post_approvals, dependent: :destroy
  has_many :post_disapprovals, dependent: :destroy
  has_many :post_replacements, foreign_key: :creator_id
  has_many :post_sets, -> { order(name: :asc) }, foreign_key: :creator_id
  has_many :post_versions
  has_many :saved_searches, -> { order(id: :asc) }, dependent: :destroy
  has_many :tag_subscriptions, dependent: :delete_all
  has_many :post_votes
  has_many :staff_notes, -> { active.order("staff_notes.id desc") }
  has_many :user_name_change_requests, -> { order(id: :asc) }
  has_many :artists, foreign_key: "linked_user_id"
  has_many :staff_wiki_refs, foreign_key: "related_id", dependent: :destroy, inverse_of: :related

  belongs_to :avatar, class_name: "Post", optional: true
  accepts_nested_attributes_for :dmail_filter, update_only: true

  module BanMethods
    def validate_ip_addr_is_not_banned
      if IpBan.is_banned?(CurrentUser.ip_addr)
        errors.add(:base, "IP address is banned")
        false
      end
    end

    def unban!
      self.level = 20
      save(validate: false) # Banned users may have malformed data
    end

    def ban_expired?
      is_restricted? && recent_ban&.expired?
    end
  end

  module NameMethods
    extend ActiveSupport::Concern

    module ClassMethods
      # TODO: find_by_name overrides the Rails dynamic finder of the same name (User has a name column).
      # find_by_name_or_id mimics the Rails dynamic finder naming convention but is purely custom.
      # name_to_id, name_or_id_to_id, name_or_id_to_id_forced, and id_to_name are also custom with
      # no Rails equivalent. All predate modern Rails conventions and add caching and custom ID syntax
      # (e.g. !<id>). Do not rename or remove without understanding the callers first.
      def name_to_id(name)
        normalized_name = normalize_name(name)
        Cache.fetch("uni:#{normalized_name}", expires_in: 4.hours) do
          User.where("lower(name) = ?", normalized_name).pick(:id)
        end
      end

      def name_or_id_to_id(name)
        if name =~ /\A!\d+\z/
          return ParseValue.safe_id(name[1..])
        end
        User.name_to_id(name)
      end

      def name_or_id_to_id_forced(name)
        if name =~ /\A\d+\z/
          return ParseValue.safe_id(name)
        end
        User.name_to_id(name)
      end

      def id_to_name(user_id)
        RequestStore[:id_name_cache] ||= {}
        if RequestStore[:id_name_cache].key?(user_id)
          return RequestStore[:id_name_cache][user_id]
        end
        name = Cache.fetch("uin:#{user_id}", expires_in: 4.hours) do
          User.where(id: user_id).pick(:name) || Danbooru.config.default_guest_name
        end
        RequestStore[:id_name_cache][user_id] = name
        name
      end

      def find_by_name(name)
        where("lower(name) = ?", normalize_name(name)).first
      end

      def find_by_name_or_id(name)
        if name =~ /\A!\d+\z/
          where("id = ?", name[1..].to_i).first
        else
          find_by_name(name)
        end
      end

      def normalize_name(name)
        name.to_s.downcase.strip.tr(" ", "_").to_s
      end
    end

    def pretty_name
      name.gsub(/([^_])_+(?=[^_])/, "\\1 \\2")
    end

    def update_cache
      Cache.write("uin:#{id}", name, expires_in: 4.hours)
      Cache.write("uni:#{User.normalize_name(name)}", id, expires_in: 4.hours)
    end
  end

  module PasswordMethods
    # Validates sessions (session[:ph]) and remember cookies; changing its value logs
    # out every existing session for the user. Folding in the TOTP ciphertext makes
    # enabling/disabling/resetting 2FA do exactly that. The totp-less branch must keep
    # the historical formula, or deploying this would log out the entire site.
    #
    # Gated on the totp_enabled bit pref (kept in sync by UserTotp callbacks) so the
    # per-request session check doesn't query user_totps for users without 2FA.
    def password_token
      if totp_enabled?
        Zlib.crc32("#{bcrypt_password_hash}:#{totp&.secret_ciphertext}")
      else
        Zlib.crc32(bcrypt_password_hash)
      end
    end

    def bcrypt_password
      BCrypt::Password.new(bcrypt_password_hash)
    end

    def encrypt_password_on_create
      self.password_hash = ""
      self.bcrypt_password_hash = User.bcrypt(password)
    end

    def encrypt_password_on_update
      return if password.blank?
      return if old_password.blank?

      if bcrypt_password == old_password
        self.bcrypt_password_hash = User.bcrypt(password)
        true
      else
        errors.add(:old_password, "is incorrect")
        false
      end
    end

    def upgrade_password(pass)
      update_columns(password_hash: "", bcrypt_password_hash: User.bcrypt(pass))
      # update_columns skips the after_update hook. The caller is logging in or
      # resetting, so there is no current session to keep.
      UserSession.revoke_all!(self, reason: "credential_change")
    end

    def invalidate_password_reset_nonces
      UserPasswordResetNonce.where(user_id: id).delete_all
    end

    # A user changing their own password keeps the session they did it from;
    # the controller re-stamps session[:ph] for it.
    def revoke_sessions_on_credential_change
      except = CurrentUser.user_session if CurrentUser.id == id
      UserSession.revoke_all!(self, reason: "credential_change", except: except)
    end

    def password_is_secure
      begin
        analysis = ZXCVBN_TESTER.test(password, [name, email])
      rescue Zxcvbn::PasswordTooLong
        errors.add(:password, "is too long")
        return
      end
      return unless analysis.score < 2
      if analysis.feedback.warning.present?
        errors.add(:password, "is insecure: #{analysis.feedback.warning}")
      else
        errors.add(:password, "is insecure")
      end
    end
  end

  module AuthenticationMethods
    extend ActiveSupport::Concern

    module ClassMethods
      def authenticate(name, pass)
        user = find_by_name(name)
        if user&.password_hash.present? && Pbkdf2.validate_password(pass, user.password_hash)
          user.upgrade_password(pass)
          user
        elsif user&.bcrypt_password_hash && user.bcrypt_password == pass
          user
        end
      end

      def authenticate_api_key(name, api_key)
        # Validate inputs: PostgreSQL expects UTF-8
        return nil unless name.is_a?(String) && name.dup.force_encoding("UTF-8").valid_encoding?
        return nil unless api_key.is_a?(String) && api_key.dup.force_encoding("UTF-8").valid_encoding?
        return nil if name.blank? || api_key.blank?

        # The find_by(name: name) will not use an index correctly
        user = find_by_name(name)
        return nil if user.nil?

        key = user.api_keys.active.find_by(key: api_key)
        return nil if key.nil?

        [user, key]
      end

      def bcrypt(pass)
        BCrypt::Password.create(pass)
      end
    end

    # Credentials that authenticate without the password; changing the hash doesn't end them.
    def revoke_api_credentials!
      api_keys.delete_all
      revoke_oauth_credentials!
    end

    # Covers tokens the user holds and tokens issued by apps they own; app rows are kept.
    def revoke_oauth_credentials!
      Doorkeeper::AccessToken.where(resource_owner_id: id, revoked_at: nil).find_each(&:revoke)
      Doorkeeper::AccessGrant.where(resource_owner_id: id, revoked_at: nil).find_each(&:revoke)

      owned_app_ids = Doorkeeper::Application.where(owner: self).pluck(:id)
      return if owned_app_ids.empty?
      Doorkeeper::AccessToken.where(application_id: owned_app_ids, revoked_at: nil).find_each(&:revoke)
      Doorkeeper::AccessGrant.where(application_id: owned_app_ids, revoked_at: nil).find_each(&:revoke)
    end
  end

  module LevelMethods
    extend ActiveSupport::Concern

    module ClassMethods
      def system
        RequestStore[:system_user] ||= find_system_user
      end

      def anonymous
        user = User.new(name: "Anonymous", created_at: Time.now)
        user.level = UserLevel::ANONYMOUS
        user.freeze.readonly!
        user
      end

      def level_hash
        UserLevel::MAPPING
      end

      def level_string(value)
        UserLevel::REVERSE_MAPPING[value] || ""
      end

      private

      def find_system_user
        id = Danbooru.config.system_user_id
        id ? User.find(id) : User.find_by!(name: Danbooru.config.system_user)
      end
    end

    # Convenience methods for checking user levels
    # Note that these method names are misleading. "is_janitor?" means "janitor and above can access this".
    # This is a naming convention that would require a large refactor to change, so we are stuck with it.
    UserLevel::MAPPING.each do |name, value|
      normalized_name = UserLevel.normalize(name)

      define_method("is_#{normalized_name}?") do
        return false unless is_verified?
        return false if id.blank?
        return false if requires_totp? && !totp_enabled?
        level >= value
      end
    end

    # Additional access check levels

    def is_logged_in?
      level > UserLevel::ANONYMOUS
    end

    def is_logged_out?
      level == UserLevel::ANONYMOUS
    end
    alias is_anonymous? is_logged_out? # Otherwise it will return true for logged in users

    def is_restricted?
      level == UserLevel::BLOCKED
    end
    alias is_banned is_restricted? # Required for API backwards compatibility

    def is_approver?
      can_approve_posts?
    end

    def requires_totp?
      return false unless Danbooru.config.require_totp_for_staff?
      return false if is_system?
      level >= UserLevel::STAFF
    end

    ### Other ###

    def promote_to!(new_level, options = {})
      UserPromotion.new(self, CurrentUser.user, new_level, options).promote!
    end

    def level_string_was
      level_string(level_was)
    end

    def level_string(value = nil)
      User.level_string(value || level)
    end

    def is_bd_staff?
      is_bd_staff
    end

    def is_artist?
      @is_artist ||= artists.any?
    end

    def is_system?
      id == User.system.id
    end

    def blank_out_nonexistent_avatars
      if avatar_id.present? && avatar.nil?
        self.avatar_id = nil
      end
    end

    def clear_cropped_avatar_on_avatar_change
      return unless saved_change_to_avatar_id?

      UserAvatarUrlCache.invalidate(id)

      return unless has_cropped_avatar?

      flag = User.flag_value_for("has_cropped_avatar")
      update_columns(bit_prefs: bit_prefs & ~flag)

      AvatarCleanupJob.perform_async(id)
    end

    def staff_cant_disable_dmail
      self.disable_user_dmails = false if is_staff?
    end

    def level_css_class
      "user-#{level_string.parameterize}"
    end

    def create_user_status
      UserStatus.create!(user_id: id)
    end
  end

  module EmailMethods
    extend ActiveSupport::Concern

    module ClassMethods
      # Carried in activation links; rotating it invalidates every outstanding link
      def generate_email_verification_key
        SecureRandom.hex(16)
      end
    end

    def is_verified?
      id.present? && email_verification_key.nil?
    end

    def mark_unverified!
      update_attribute(:email_verification_key, User.generate_email_verification_key)
    end

    def email_verification_key_matches?(key)
      return false unless key.is_a?(String) && key.present? && email_verification_key.present?
      ActiveSupport::SecurityUtils.secure_compare(email_verification_key, key)
    end

    def mark_verified!
      update_attribute(:email_verification_key, nil)
    end

    def enable_email_verification?
      # Allow admins to edit users with blank/duplicate emails
      return false if is_admin_edit && !email_changed?
      Danbooru.config.enable_email_verification? && validate_email_format
    end

    def validate_email_address_allowed
      if EmailBlacklist.is_banned?(email)
        errors.add(:base, "Email address may not be used")
        false
      end
    end

    def normalize_email_address
      address = email.to_s.strip
      return if address.blank?

      @email_had_display_name = false # Used in validation later
      parsed = Mail::Address.new(address)
      return if parsed.address.nil?
      @email_had_display_name = true if address != parsed.address

      local, domain = parsed.address.split("@", 2)
      return if local.nil? || domain.nil?

      self.email = "#{local}@#{domain.downcase}"
    rescue Mail::Field::ParseError
      # Do nothing; validation will catch this later
    end
  end

  module BlacklistMethods
    extend ActiveSupport::Concern

    VALID_BLACKLIST_RULE_TYPES = %w[normal protected].freeze

    module ClassMethods
      def blacklist_rules_from_legacy(text)
        text.to_s.split(/\r?\n/).filter_map do |line|
          cleaned = line.strip
          next if cleaned.empty?

          {
            "name"  => "",
            "lines" => [cleaned],
            "type"  => "normal",
          }
        end
      end

      def legacy_blacklist_from_rules(rules)
        Array(rules).flat_map { |rule| Array(rule["lines"]) }.uniq.join("\n")
      end

      def extract_blacklist_tag_names(lines)
        category_pattern = TagCategory::MAPPING.keys.sort_by { |x| -x.size }.join("|")
        lines.flat_map do |line|
          cleaned = line.to_s.dup
          cleaned.gsub!(/(^| )(-)?(#{category_pattern}):(\S)/i, "\\1\\2\\4")
          cleaned.gsub!(/, (-)?(#{category_pattern}):(\S)/i, ", \\1\\3")
          cleaned = cleaned.downcase.sub(/(?: |^)#.*/, "")
          cleaned.split.filter_map do |token|
            tag = token.gsub(/\A[-~]+/, "")
            tag unless tag.empty?
          end
        end.uniq
      end

      def rewrite_blacklists!(tag_pattern, overrides: nil)
        User.without_timeout do
          User.where_ilike(:blacklisted_tags, "*#{tag_pattern}*").find_in_batches(batch_size: 50) do |users|
            all_lines = users.flat_map do |user|
              if user.blacklist_rules.present?
                user.blacklist_rules.flat_map { |rule| Array(rule["lines"]) }
              else
                user.blacklisted_tags.to_s.split("\n")
              end
            end
            TagAlias.with_preloaded(extract_blacklist_tag_names(all_lines)) do
              users.each do |user|
                user.rewrite_blacklist!(overrides: overrides)
              end
            end
          end
        end
      end
    end

    def blacklist_rules=(value)
      @blacklist_rules_assigned = true
      super
    end

    def blacklist_rules_assigned?
      @blacklist_rules_assigned == true
    end

    def effective_blacklist_rules
      return blacklist_rules if blacklist_rules.present?
      return [] if blacklisted_tags.blank?

      User.blacklist_rules_from_legacy(blacklisted_tags)
    end

    def normalize_blacklist
      if blacklist_rules_assigned?
        normalize_blacklist_rules
      elsif blacklisted_tags_changed?
        normalize_legacy_blacklist
      end
    end

    def validate_blacklist_rules
      if @blacklist_rule_errors.present?
        @blacklist_rule_errors.each { |message| errors.add(:blacklist_rules, message) }
        return
      end

      return unless blacklist_rules_changed?

      rule_errors, = process_blacklist_rules(blacklist_rules, alias_lines: false)
      rule_errors.each { |message| errors.add(:blacklist_rules, message) }
    end

    def rewrite_blacklist!(overrides: nil)
      if blacklist_rules.present?
        fixed_rules = blacklist_rules.filter_map do |rule|
          rewritten = TagAlias.to_aliased_query(
            Array(rule["lines"]).join("\n"),
            overrides: overrides,
            comments: true,
          )
          lines = rewritten.split("\n").map(&:strip).compact_blank.uniq
          next if lines.empty?

          {
            "name"  => rule["name"].to_s.strip,
            "lines" => lines,
            "type"  => rule["type"],
          }
        end
        fixed_legacy = User.legacy_blacklist_from_rules(fixed_rules)
        return if fixed_rules == blacklist_rules && fixed_legacy == blacklisted_tags

        update_columns(blacklist_rules: fixed_rules, blacklisted_tags: fixed_legacy)
      else
        fixed_legacy = TagAlias.to_aliased_query(blacklisted_tags, overrides: overrides, comments: true)
        return if fixed_legacy == blacklisted_tags

        update_column(:blacklisted_tags, fixed_legacy)
      end
    end

    def normalize_favorite_tags
      tag_names = TagQuery.scan_recursive(favorite_tags.to_s, strip_prefixes: true)
                          .grep_v(/\A[()]+\z/) # Strip parentheses. These have no meaning here.
                          .uniq
      self.favorite_tags = TagAlias.to_aliased(tag_names).join(" ")
    end

    def validate_favorite_tags_count
      return if favorite_tags.blank?
      errors.add(:favorite_tags, "has too many tags (maximum is 200)") if favorite_tags.split.size > 200
    end

    def is_blacklisting_user?(user)
      return false if blacklisted_tags.blank?
      bltags = blacklisted_tags.split("\n").map(&:downcase)
      strings = %W[user:#{user.name.downcase} user:!#{user.id} username:#{user.name.downcase} userid:#{user.id}]
      strings.any? { |str| bltags.include?(str) }
    end

    private

    def clear_blacklist_rules_assigned
      @blacklist_rules_assigned = false
    end

    def normalize_legacy_blacklist
      @blacklist_rule_errors = []
      if blacklisted_tags.present?
        normalized_lines = TagAlias.to_aliased_query(blacklisted_tags, comments: true)
                                   .split("\n")
                                   .map(&:strip)
                                   .compact_blank
                                   .uniq
        normalized_text = normalized_lines.join("\n")
        self[:blacklisted_tags] = normalized_text
        self[:blacklist_rules] = User.blacklist_rules_from_legacy(normalized_text)
      else
        self[:blacklisted_tags] = blacklisted_tags.nil? ? nil : ""
        self[:blacklist_rules] = []
      end
    end

    def normalize_blacklist_rules
      @blacklist_rule_errors, normalized = process_blacklist_rules(blacklist_rules, alias_lines: true)
      return unless @blacklist_rule_errors.empty?

      self[:blacklist_rules] = normalized
      self[:blacklisted_tags] = User.legacy_blacklist_from_rules(normalized)
    end

    def process_blacklist_rules(rules, alias_lines:)
      unless rules.is_a?(Array)
        return [["must be an array"], nil]
      end

      rule_errors = []
      prepared = rules.each_with_index.filter_map do |raw_rule, index|
        prepare_blacklist_rule(raw_rule, index, rule_errors)
      end

      return [rule_errors, nil] unless rule_errors.empty?
      return [[], prepared.map { |rule| rule.slice("name", "lines", "type") }] unless alias_lines

      alias_blacklist_rules(prepared, rule_errors)
    end

    def prepare_blacklist_rule(raw_rule, index, rule_errors)
      unless raw_rule.is_a?(Hash)
        rule_errors << "entry at index #{index} must be an object"
        return nil
      end

      rule = raw_rule.stringify_keys
      raw_name = rule["name"]
      if !raw_name.nil? && !raw_name.is_a?(String)
        rule_errors << "entry at index #{index} name must be a string"
      end

      rule_type = rule["type"]
      unless rule_type.is_a?(String) && VALID_BLACKLIST_RULE_TYPES.include?(rule_type)
        rule_errors << "entry at index #{index} has an invalid type"
      end

      raw_lines = rule["lines"]
      if !raw_lines.is_a?(Array)
        rule_errors << "entry at index #{index} lines must be an array"
        return nil
      elsif raw_lines.any? { |line| !line.is_a?(String) }
        rule_errors << "entry at index #{index} lines must contain only strings"
        return nil
      end

      cleaned_lines = raw_lines.flat_map { |line| line.split(/\r?\n/) }.map(&:strip).compact_blank
      if cleaned_lines.empty?
        rule_errors << "entry at index #{index} must contain at least one non-empty line"
        return nil
      end

      {
        "index" => index,
        "name"  => raw_name.to_s.strip,
        "lines" => cleaned_lines,
        "type"  => rule_type,
      }
    end

    def alias_blacklist_rules(prepared, rule_errors)
      all_lines = prepared.flat_map { |rule| rule["lines"] }
      normalized = []

      TagAlias.with_preloaded(User.extract_blacklist_tag_names(all_lines)) do
        prepared.each do |rule|
          rewritten = TagAlias.to_aliased_query(rule["lines"].join("\n"), comments: true)
          aliased_lines = rewritten.split("\n").map(&:strip).compact_blank.uniq
          if aliased_lines.empty?
            rule_index = rule["index"]
            rule_errors << "entry at index #{rule_index} must contain at least one valid line"
            next
          end

          normalized << {
            "name"  => rule["name"],
            "lines" => aliased_lines,
            "type"  => rule["type"],
          }
        end
      end

      return [rule_errors, nil] unless rule_errors.empty?

      [rule_errors, normalized]
    end
  end

  module SavedSearchMethods
    # Total new-post count across tracked saved searches ({ count:, fresh: }), from cache
    # only — the request path never queries OpenSearch. A stale or missing entry kicks off a
    # background refresh (the sidekiq lock dedups concurrent kicks) while its last known count
    # keeps being served; the page re-reads it via saved_searches#badge. Returns nil for
    # users without tracked searches.
    def saved_search_badge
      return nil unless is_logged_in? && has_tracked_saved_searches
      summary = SavedSearch.badge_summary(self)
      # No site argument on the primary site, so its payload (and unique-lock digest) is unchanged
      SavedSearchBadgeJob.perform_async(id, CurrentUser.safe_mode? || false, *[CurrentSite.cache_key].compact) unless summary[:fresh]
      summary
    end
  end

  module ForumMethods
    def has_forum_been_updated?
      return false unless is_logged_in? && forum_notification_dot
      max_updated_at = ForumTopic.visible(self).order(updated_at: :desc).first&.updated_at
      return false if max_updated_at.nil?
      return true if last_forum_read_at.nil?
      max_updated_at > last_forum_read_at
    end

    def has_viewed_thread?(id, last_updated)
      @topic_views ||= forum_topic_visits.pluck(:forum_topic_id, :last_read_at).to_h
      @topic_views.key?(id) && @topic_views[id] >= last_updated
    end
  end

  module ThrottleMethods
    def throttle_reason(reason, timeframe = "hourly")
      reasons = {
        REJ_NEWBIE: "can not yet perform this action. Account is too new",
        REJ_LIMITED: "reached the #{timeframe} limit for this action",
      }
      reasons.fetch(reason, "unknown throttle reason, please report this as a bug")
    end

    def upload_reason_string(reason)
      reasons = {
        REJ_UPLOAD_HOURLY: "have reached your hourly upload limit",
        REJ_UPLOAD_EDIT: "have no remaining tag edits available",
        REJ_UPLOAD_LIMIT: "have reached your upload limit",
        REJ_UPLOAD_NEWBIE: "cannot upload during your first week",
        REJ_UPLOAD_DISABLED: "are not allowed to upload posts",
      }
      reasons.fetch(reason, "unknown upload rejection reason")
    end
  end

  module LimitMethods
    def younger_than(duration)
      return false if Danbooru.config.disable_age_checks?
      created_at > duration.ago
    end

    def older_than(duration)
      return true if Danbooru.config.disable_age_checks?
      created_at < duration.ago
    end

    def self.create_user_throttle(name, limiter, checker, newbie_duration)
      define_method(:"#{name}_limit", limiter)

      define_method(:"can_#{name}_with_reason") do
        return true if Danbooru.config.disable_throttles?
        return send(checker) if checker && send(checker)
        return :REJ_NEWBIE if newbie_duration && younger_than(newbie_duration)
        return :REJ_LIMITED if send("#{name}_limit") <= 0
        true
      end
    end

    def token_bucket
      @token_bucket ||= UserThrottle.new({ prefix: "thtl:", duration: 1.minute }, self)
    end

    def general_bypass_throttle?
      is_privileged?
    end

    create_user_throttle(:artist_edit, -> { Danbooru.config.artist_edit_limit - ArtistVersion.for_user(id).where("updated_at > ?", 1.hour.ago).count },
                         :general_bypass_throttle?, 7.days)
    create_user_throttle(:post_edit, -> { Danbooru.config.post_edit_limit - PostVersion.for_user(id).where("updated_at > ?", 1.hour.ago).count },
                         :general_bypass_throttle?, 7.days)
    create_user_throttle(:wiki_edit, -> { Danbooru.config.wiki_edit_limit - WikiPageVersion.for_user(id).where("updated_at > ?", 1.hour.ago).count },
                         :general_bypass_throttle?, 7.days)
    create_user_throttle(:pool, -> { Danbooru.config.pool_limit - Pool.for_user(id).where("created_at > ?", 1.hour.ago).count },
                         :is_staff?, 7.days)
    create_user_throttle(:pool_edit, -> { Danbooru.config.pool_edit_limit - PoolVersion.for_user(id).where("updated_at > ?", 1.hour.ago).count },
                         :is_staff?, 3.days)
    create_user_throttle(:pool_post_edit, -> { Danbooru.config.pool_post_edit_limit - PoolVersion.for_user(id).where("updated_at > ?", 1.hour.ago).group(:pool_id).count(:pool_id).length },
                         :general_bypass_throttle?, 7.days)
    create_user_throttle(:note_edit, -> { Danbooru.config.note_edit_limit - NoteVersion.for_user(id).where("updated_at > ?", 1.hour.ago).count },
                         :general_bypass_throttle?, 3.days)
    create_user_throttle(:comment, -> { Danbooru.config.member_comment_limit - Comment.for_creator(id).where("created_at > ?", 1.hour.ago).count },
                         :general_bypass_throttle?, 7.days)
    create_user_throttle(:forum_post, -> { Danbooru.config.member_comment_limit - ForumPost.for_user(id).where("created_at > ?", 1.hour.ago).count },
                         nil, 3.days)
    create_user_throttle(:blip, -> { Danbooru.config.blip_limit - Blip.for_creator(id).where("created_at > ?", 1.hour.ago).count },
                         :general_bypass_throttle?, 3.days)
    create_user_throttle(:dmail_minute, -> { Danbooru.config.dmail_minute_limit - Dmail.sent_by_id(id).where("created_at > ?", 1.minute.ago).count },
                         nil, 7.days)
    create_user_throttle(:dmail, -> { Danbooru.config.dmail_limit - Dmail.sent_by_id(id).where("created_at > ?", 1.hour.ago).count },
                         nil, 7.days)
    create_user_throttle(:dmail_day, -> { Danbooru.config.dmail_day_limit - Dmail.sent_by_id(id).where("created_at > ?", 1.day.ago).count },
                         nil, 7.days)
    create_user_throttle(:comment_vote, -> { Danbooru.config.comment_vote_limit - CommentVote.for_user(id).where("created_at > ?", 1.hour.ago).count },
                         :general_bypass_throttle?, 3.days)
    create_user_throttle(:post_vote, -> {
      # This looks horrid, but it does seem to be the fastest way to check if the user has hit the hourly post vote limit.
      # With a limited dataset, this query is about 3-4 times faster than a straightforward count.
      result = ApplicationRecord.connection.execute(ApplicationRecord.sanitize_sql([
        "SELECT COUNT(*) FROM ( SELECT post_id FROM post_votes WHERE user_id = ? AND created_at > ? LIMIT ? ) as a;",
        id, 1.hour.ago, Danbooru.config.post_vote_limit + 1,
      ]))
      return false if result.blank?
      Danbooru.config.post_vote_limit - result[0].count
    }, :general_bypass_throttle?, nil)
    create_user_throttle(:post_flag, -> { Danbooru.config.post_flag_limit - PostFlag.for_creator(id).where("created_at > ?", 1.hour.ago).count },
                         :can_approve_posts?, 3.days)

    # Ticket Throttles
    create_user_throttle(
      :ticket_hourly,
      -> { (Danbooru.config.ticket_hourly_limit || Float::INFINITY) - Ticket.for_creator(id).where("created_at > ?", 1.hour.ago).count },
      :general_bypass_throttle?,
      3.days,
    )
    create_user_throttle(
      :ticket_daily,
      -> { (Danbooru.config.ticket_daily_limit || Float::INFINITY) - Ticket.for_creator(id).where("created_at > ?", 1.day.ago).count },
      :general_bypass_throttle?,
      3.days,
    )
    create_user_throttle(
      :ticket_active,
      -> { (Danbooru.config.ticket_active_limit || Float::INFINITY) - Ticket.for_creator(id).active.count },
      :general_bypass_throttle?,
      3.days,
    )

    # Appeal Throttles
    create_user_throttle(
      :appeal_hourly,
      -> { (Danbooru.config.ticket_hourly_limit || Float::INFINITY) - Appeal.for_creator(id).where("created_at > ?", 1.hour.ago).count },
      :general_bypass_throttle?,
      3.days,
    )
    create_user_throttle(
      :appeal_daily,
      -> { (Danbooru.config.ticket_daily_limit || Float::INFINITY) - Appeal.for_creator(id).where("created_at > ?", 1.day.ago).count },
      :general_bypass_throttle?,
      3.days,
    )
    create_user_throttle(
      :appeal_active,
      -> { (Danbooru.config.ticket_active_limit || Float::INFINITY) - Appeal.for_creator(id).active.count },
      :general_bypass_throttle?,
      3.days,
    )

    create_user_throttle(:suggest_tag, -> { Danbooru.config.tag_suggestion_limit - (TagAlias.for_creator(id).where("created_at > ?", 1.hour.ago).count + TagImplication.for_creator(id).where("created_at > ?", 1.hour.ago).count + BulkUpdateRequest.for_creator(id).where("created_at > ?", 1.hour.ago).count) },
                         :is_staff?, 7.days)
    create_user_throttle(:forum_vote, -> { Danbooru.config.forum_vote_limit - ForumPostVote.by(id).where("created_at > ?", 1.hour.ago).count },
                         :is_staff?, 3.days)

    def can_remove_from_pools?
      is_member? && older_than(7.days)
    end

    def can_discord?
      is_member? && older_than(7.days)
    end

    def can_view_flagger?(flagger_id)
      is_staff? || flagger_id == id
    end

    def can_view_flagger_on_post?(flag)
      is_staff? || flag.creator_id == id
    end

    def can_replace?
      is_staff? || replacements_beta?
    end

    def can_manage_oauth_applications?
      is_staff? || oauth_applications_beta?
    end

    def can_view_staff_notes?
      is_staff?
    end

    def can_handle_takedowns?
      is_bd_staff?
    end

    def can_edit_avoid_posting_entries?
      is_bd_staff?
    end

    def can_undo_post_versions?
      is_member?
    end

    def can_revert_post_versions?
      is_member?
    end

    def can_upload_with_reason
      if no_uploading?
        :REJ_UPLOAD_DISABLED
      elsif hourly_upload_limit <= 0 && !Danbooru.config.disable_throttles?
        :REJ_UPLOAD_HOURLY
      elsif upload_free?
        true
      elsif can_approve_posts?
        true
      elsif younger_than(7.days)
        :REJ_UPLOAD_NEWBIE
      elsif !is_privileged? && post_edit_limit <= 0 && !Danbooru.config.disable_throttles?
        :REJ_UPLOAD_EDIT
      elsif upload_slots <= 0 && !Danbooru.config.disable_throttles?
        :REJ_UPLOAD_LIMIT
      else
        true
      end
    end

    def hourly_upload_limit
      @hourly_upload_limit ||= begin
        post_count = posts.where("created_at >= ?", 1.hour.ago).count
        replacement_count = can_approve_posts? ? 0 : post_replacements.where("created_at >= ? and status != ?", 1.hour.ago, "original").count
        # Uploads still being processed are posts-to-be; without this a burst could outrun the limit.
        in_flight_count = uploads.in_flight.count
        Danbooru.config.hourly_upload_limit - post_count - replacement_count - in_flight_count
      end
    end

    # Concurrent queued-upload budget for below-threshold users.
    # Increases with approved uploads, decreases with pending and deleted uploads.
    def upload_slots
      return 0 if no_uploading?

      pieces = upload_slots_pieces
      [upload_slots_max - pieces[:pending], 0].max
    end

    def upload_slots_max
      return 0 if no_uploading?

      upload_slots_max_unclamped.clamp(0, upload_slot_ceiling)
    end

    # Can go below 0; staff need the real value to see how far a user has fallen.
    def upload_slots_max_unclamped
      pieces = upload_slots_pieces
      pieces[:base] + (pieces[:approved] / 10) - (pieces[:deleted] / 4)
    end

    # The base_upload_limit that yields `target` maximum slots with the current counts.
    def base_upload_limit_for_slots(target)
      pieces = upload_slots_pieces
      target.to_i.clamp(0, upload_slot_ceiling) - (pieces[:approved] / 10) + (pieces[:deleted] / 4)
    end

    def upload_slot_ceiling
      Danbooru.config.upload_slots_base * 5
    end

    def upload_slots_pieces
      @upload_slots_pieces ||= begin
        deleted_count = Post.deleted.for_user(id).count
        rejected_replacement_count = post_replacement_rejected_count
        replaced_penalize_count = own_post_replaced_penalize_count
        unapproved_count = Post.pending_or_flagged.for_user(id).count
        unapproved_replacements_count = post_replacements.pending.count
        in_flight_upload_count = uploads.in_flight.count
        approved_count = Post.for_user(id).where(is_flagged: false, is_deleted: false, is_pending: false).count

        {
          base: base_upload_limit,
          deleted: deleted_count + replaced_penalize_count + rejected_replacement_count,
          deleted_ignore: own_post_replaced_count - replaced_penalize_count,
          pending: unapproved_count + unapproved_replacements_count + in_flight_upload_count,
          approved: approved_count,
        }
      end
    end

    def post_upload_throttle
      @post_upload_throttle ||= is_privileged? ? hourly_upload_limit : [hourly_upload_limit, post_edit_limit].min
    end

    def tag_query_limit
      Danbooru.config.tag_query_limit
    end

    def favorite_limit
      return (Danbooru.config.default_favorite_limit * 2) if raised_favorite_limit?
      Danbooru.config.default_favorite_limit
    end

    def api_regen_multiplier
      1
    end

    def api_burst_limit
      # can make this many api calls at once before being bound by
      # api_regen_multiplier refilling your pool
      if is_former_staff?
        120
      elsif is_privileged?
        90
      else
        60
      end
    end

    def remaining_api_limit
      token_bucket.uncached_count
    end

    def statement_timeout
      Integer(Danbooru.config.statement_timeout)
    end

    def api_key_limit
      if is_staff?
        30
      elsif is_privileged?
        15
      else
        8
      end
    end

    def oauth_application_limit
      api_key_limit
    end
  end

  module KarmaMethods
    # Stored karma, may be negative.
    def upload_karma
      user_status&.upload_karma || 0
    end

    def upload_karma=(value)
      value = value.to_i
      old = upload_karma
      delta = value - old
      return if delta == 0

      UserStatus.adjust_karma(id, delta, :staff_override, data: { old_karma: old, new_karma: value })
      user_status&.reload
    end

    def upload_karma_level
      User.level_from_karma(upload_karma)
    end

    def upload_karma_percent
      level = upload_karma_level
      return 0 if level >= User.max_karma_level
      current_level_karma = User.required_karma_for_level(level)
      next_level_karma = User.required_karma_for_level(level + 1)

      # Ensure we don't divide by zero
      return 100 if next_level_karma == current_level_karma

      ((upload_karma - current_level_karma) / (next_level_karma - current_level_karma).to_f * 100).round.clamp(0, 100)
    end

    # Once the upload karma level reaches the free threshold, uploads bypass the review queue.
    def upload_karma_free?
      return false if Danbooru.config.upload_karma_free_threshold.nil?
      return false if no_karma_free?
      upload_karma_level >= Danbooru.config.upload_karma_free_threshold
    end

    # Effective queue bypass. The staff bypass-ban (no_karma_free) beats the manual
    # staff grant (can_upload_free), which works even when
    # upload_karma_free_threshold is nil (karma auto-bypass disabled site-wide).
    def upload_free?
      return false if no_karma_free?
      can_upload_free? || upload_karma_free?
    end
  end

  module GlobalKarmaMethods
    def required_karma_for_level(level)
      level = level.to_i
      return 0 if level <= 0
      (upload_karma_l1 * (10**((level - 1) / upload_karma_scale))).ceil
    end

    def level_from_karma(karma)
      # Calculated from the `upload_karma` column. Threshold values pulled from the config file.
      return 0 if karma < upload_karma_l1
      level = (Math.log10(karma / upload_karma_l1) * upload_karma_scale).floor + 1
      [level, max_karma_level].min
    end

    def max_karma_level = 10

    private

    def upload_karma_l1 = Danbooru.config.upload_karma_l1_threshold.to_f
    def upload_karma_l10 = Danbooru.config.upload_karma_l10_threshold.to_f
    def upload_karma_scale = (User.max_karma_level - 1) / Math.log10(upload_karma_l10 / upload_karma_l1)
  end

  module ApiMethods
    # All user JSON goes through UserBlueprint, including implicit serialization
    # (respond_with, to_json, nested includes). Only the default view is used here.
    def serializable_hash(*)
      UserBlueprint.render_as_hash(self).as_json
    end
  end

  module CountMethods
    def wiki_page_version_count
      user_status&.wiki_edit_count || 0
    end

    def post_update_count
      user_status&.post_update_count || 0
    end

    def post_upload_count
      user_status&.post_count || 0
    end

    def post_deleted_count
      user_status&.post_deleted_count || 0
    end

    def note_version_count
      user_status&.note_count || 0
    end

    def note_update_count
      note_version_count
    end

    def artist_version_count
      user_status&.artist_edit_count || 0
    end

    def pool_version_count
      user_status&.pool_edit_count || 0
    end

    def forum_post_count
      user_status&.forum_post_count || 0
    end

    def favorite_count
      user_status&.favorite_count || 0
    end

    def comment_count
      user_status&.comment_count || 0
    end

    def blip_count
      user_status&.blip_count || 0
    end

    def flag_count
      user_status&.post_flag_count || 0
    end

    def ticket_count
      user_status&.ticket_count || 0
    end

    def appeal_count
      user_status&.appeal_count || 0
    end

    def set_count
      user_status&.set_count || 0
    end

    ## !DB
    # UserFeedback entries for the user.
    # Preferable to using individual methods below, since these are almost always displayed together.
    def feedback_pieces
      @feedback_pieces ||= begin
        count = {
          deleted: 0,
          negative: 0,
          neutral: 0,
          positive: 0,

          active: 0,
        }

        feedback.each do |one|
          if one.is_deleted
            count[:deleted] += 1
            next
          end

          count[one.category.to_sym] += 1
        end

        count[:active] = count[:negative] + count[:neutral] + count[:positive]

        count
      end
    end

    def positive_feedback_count
      feedback_pieces[:positive]
    end

    def neutral_feedback_count
      feedback_pieces[:neutral]
    end

    def negative_feedback_count
      feedback_pieces[:negative]
    end

    def deleted_feedback_count
      feedback_pieces[:deleted]
    end

    def post_replacement_rejected_count
      user_status&.post_replacement_rejected_count || 0
    end

    def own_post_replaced_count
      user_status&.own_post_replaced_count || 0
    end

    def own_post_replaced_penalize_count
      user_status&.own_post_replaced_penalize_count || 0
    end

    def refresh_counts!
      self.class.without_timeout do
        UserStatus.where(user_id: id).update_all(
          post_count: Post.for_user(id).count,
          post_deleted_count: Post.for_user(id).deleted.count,
          post_update_count: PostVersion.for_user(id).count,
          favorite_count: Favorite.for_user(id).count,
          note_count: NoteVersion.for_user(id).count,
          own_post_replaced_count: PostReplacement.for_uploader_on_approve(id).count,
          own_post_replaced_penalize_count: PostReplacement.penalized.for_uploader_on_approve(id).count,
          post_replacement_rejected_count: post_replacements.rejected.count,
        )
      end
    end
  end

  module SearchMethods
    def admins
      where("level = ?", UserLevel::ADMIN)
    end

    def with_email(email)
      if email.blank?
        where("FALSE")
      else
        where("lower(email) = lower(?)", email)
      end
    end

    def search(params)
      q = super

      q = q.attribute_matches(:level, params[:level])

      if params[:about_me].present?
        q = q.attribute_matches(:profile_about, params[:about_me]).or(attribute_matches(:profile_artinfo, params[:about_me]))
      end

      if params[:avatar_id].present?
        q = q.where(avatar_id: params[:avatar_id])
      end

      if params[:email_matches].present?
        q = q.where_ilike(:email, params[:email_matches])
      end

      if params[:name_matches].present?
        q = q.where_ilike(:name, normalize_name(params[:name_matches]))
      end

      if params[:min_level].present?
        q = q.where("level >= ?", params[:min_level].to_i)
      end

      if params[:max_level].present?
        q = q.where("level <= ?", params[:max_level].to_i)
      end

      if params[:ip_addr].present?
        q = q.where("last_ip_addr <<= ?", params[:ip_addr])
      end

      # Handle boolean params
      include_mask = 0
      exclude_mask = 0

      %i[can_approve_posts can_upload_free].each do |x|
        next if params[x].blank?
        attr_idx = BOOLEAN_ATTRIBUTES.index(x.to_s)
        next if attr_idx.nil?

        bit = (1 << attr_idx)
        if params[x].to_s.truthy?
          include_mask |= bit
        elsif params[x].to_s.falsy?
          exclude_mask |= bit
        end
      end

      if include_mask > 0
        q = q.where("(bit_prefs & :mask) = :mask", mask: include_mask)
      end

      if exclude_mask > 0
        q = q.where("(bit_prefs & :mask) = 0", mask: exclude_mask)
      end

      if params[:can_karma_free].present? && Danbooru.config.upload_karma_free_threshold.present?
        required_karma = User.required_karma_for_level(Danbooru.config.upload_karma_free_threshold)
        if params[:can_karma_free].to_s.truthy?
          q = q.joins(:user_status).where("user_statuses.upload_karma >= ?", required_karma)
        elsif params[:can_karma_free].to_s.falsy?
          q = q.joins(:user_status).where("user_statuses.upload_karma < ?", required_karma)
        end
      end

      # Check if the join is necessary
      if params[:order].present? && %w[post_upload_count note_count post_update_count upload_karma].include?(params[:order])
        q = q.joins(:user_status)
      end

      case params[:order]
      when "name"
        q = q.order("name")
      when "post_upload_count"
        q = q.order("user_statuses.post_count desc")
      when "note_count"
        q = q.order("user_statuses.note_count desc")
      when "post_update_count"
        q = q.order("user_statuses.post_update_count desc")
      when "upload_karma"
        q = q.order("user_statuses.upload_karma desc")
      else
        q = q.apply_basic_order(params)
      end

      q
    end
  end

  concerning :SockPuppetMethods do
    def validate_sock_puppets
      if User.where(last_ip_addr: CurrentUser.ip_addr).where("created_at > ?", 1.day.ago).exists?
        errors.add(:last_ip_addr, "was used recently for another account and cannot be reused for another day")
      end
    end
  end

  include BanMethods
  include NameMethods
  include PasswordMethods
  include AuthenticationMethods
  include LevelMethods
  include EmailMethods
  include BlacklistMethods
  include ForumMethods
  include SavedSearchMethods
  include LimitMethods
  include KarmaMethods
  include ApiMethods
  include CountMethods
  extend SearchMethods
  extend ThrottleMethods
  extend GlobalKarmaMethods

  def has_mail?
    unread_dmail_count > 0
  end

  def recalculate_unread_dmail_count!
    update_columns(unread_dmail_count: dmails.unread.count)
    reload
  end

  def has_custom_style?
    custom_style.present? && !custom_style.strip.empty?
  end

  def hide_favorites?
    return false if CurrentUser.is_moderator?
    return false if CurrentUser.user.id == id
    return true if is_restricted?
    enable_privacy_mode?
  end

  def compact_uploader?
    post_upload_count >= 10 && enable_compact_uploader?
  end

  def initialize_attributes
    return if Rails.env.test?
    Danbooru.config.customize_new_user(self)
  end

  def presenter
    @presenter ||= UserPresenter.new(self)
  end

  # Copied from UserNameValidator. Check back later how effective this was.
  # Users with invalid names may be automatically renamed in the future.
  def name_error
    if name.length > 20 || name.length < 2
      "must be 2 to 20 characters long"
    elsif name !~ /\A[a-zA-Z0-9\-_~']+\z/
      "must contain only alphanumeric characters, hyphens, apostrophes, tildes and underscores"
    elsif name =~ /\A[_\-~']/
      "must not begin with a special character"
    elsif name =~ /_{2}|-{2}|~{2}|'{2}/
      "must not contain consecutive special characters"
    elsif name =~ /\A_|_\z/
      "cannot begin or end with an underscore"
    elsif name =~ /\A[0-9]+\z/
      "cannot consist of numbers only"
    end
  end

  def reload(options = nil)
    super
    @upload_slots_pieces = nil
    @feedback_pieces = nil
    @is_artist = nil
    @blacklist_rules_assigned = false
    @blacklist_rule_errors = nil
    self
  end

  private

  def enqueue_automod_user_check
    AutomodUserCheckJob.perform_async(id, true, false)
  end

  def enqueue_automod_user_update_check
    check_username = saved_change_to_name?
    check_profile = saved_change_to_profile_about? || saved_change_to_profile_artinfo?
    AutomodUserCheckJob.perform_async(id, check_username, check_profile)
  end
end
