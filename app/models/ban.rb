# frozen_string_literal: true

class Ban < ApplicationRecord
  include Danbooru::HasBitFlags
  has_bit_flags %w[prevent_login], field: "ban_flags"

  # Privilege-granting user flags stripped on ban; not restored on unban.
  REVOKED_USER_FLAGS = {
    "can_approve_posts" => "approve posts",
    "can_upload_free" => "unlimited uploads",
    "replacements_beta" => "replacements beta",
    "oauth_applications_beta" => "oauth applications beta",
    "tag_warden" => "tag warden",
  }.freeze

  MAX_DURATION_DAYS = 36_500

  after_create :create_feedback
  after_create :update_user_on_create
  after_create :revoke_oauth_credentials
  after_create :create_ban_mod_action
  after_create :push_pubsub_ban
  after_update :update_user_on_update
  after_update :create_ban_update_mod_action
  after_update :push_pubsub_update
  after_destroy :update_user_on_destroy
  after_destroy :create_unban_mod_action
  after_destroy :push_pubsub_unban
  belongs_to :user
  belongs_to :banner, :class_name => "User"
  validate :user_is_inferior
  validates :user_id, :reason, :duration, presence: true
  validates :duration, numericality: { less_than_or_equal_to: MAX_DURATION_DAYS }, allow_nil: true
  before_validation :initialize_banner_id, :on => :create

  scope :unexpired, -> { where("bans.expires_at > ? OR bans.expires_at IS NULL", Time.now) }
  scope :expired, -> { where("bans.expires_at IS NOT NULL").where("bans.expires_at <= ?", Time.now) }

  def self.is_banned?(user)
    exists?(["user_id = ? AND (expires_at > ? OR expires_at IS NULL)", user.id, Time.now])
  end

  def self.search(params)
    q = super

    q = q.where_user(:banner_id, :banner, params)
    q = q.where_user(:user_id, :user, params)

    q = q.attribute_matches(:reason, params[:reason_matches])

    q = q.expired if params[:expired].to_s.truthy?
    q = q.unexpired if params[:expired].to_s.falsy?

    case params[:order]
    when "expires_at_desc"
      q = q.order("bans.expires_at desc")
    else
      q = q.apply_basic_order(params)
    end

    q
  end

  def self.prune!
    expired.includes(:user).find_each do |ban|
      ban.user.unban! if ban.user.ban_expired?
    end
  end

  def initialize_banner_id
    self.banner_id = CurrentUser.id if self.banner_id.blank?
  end

  def user_is_inferior
    if user
      # Explicit level checks are necessary here to avoid inversion over `is_verified?` and `requires_totp?`
      if user.level >= UserLevel::ADMIN
        errors.add(:base, "You can never ban an admin.")
        false
      elsif (user.is_bd_staff? || user.is_bd_auditor?) && !banner.is_bd_staff?
        errors.add(:base, "Only BD staff can ban BD staff.")
        false
      elsif user.level >= UserLevel::MODERATOR && banner.is_admin?
        true
      elsif user.level >= UserLevel::MODERATOR
        errors.add(:base, "Only admins can ban moderators.")
        false
      elsif banner.is_admin? || banner.is_moderator?
        true
      else
        errors.add(:base, "No one else can ban.")
        false
      end
    end
  end

  def update_user_on_create
    user.level = UserLevel::BLOCKED
    revoked = REVOKED_USER_FLAGS.select { |flag, _| user.send("#{flag}?") }
    revoked.each_key { |flag| user.send("#{flag}=", false) }
    # Don't validate in order for deleted users to be bannable
    user.save(validate: false)
    ModAction.log(:user_flags_change, { user_id: user.id, added: [], removed: revoked.values }) if revoked.any?
  end

  def update_user_on_update
    user.level = UserLevel::BLOCKED
    user.save(validate: false)
  end

  def update_user_on_destroy
    user.level = UserLevel::MEMBER
    user.save(validate: false)
  end

  def revoke_oauth_credentials
    user.revoke_oauth_credentials!
  end

  def user_name
    user ? user.name : nil
  end

  def user_name=(username)
    self.user_id = User.name_to_id(username)
  end

  def duration=(dur)
    dur = dur.to_i
    # Any negative value means permanent; store it as -1
    dur = -1 if dur < 0
    if dur < 0
      self.expires_at = nil
    elsif dur <= MAX_DURATION_DAYS # larger values fail validation; avoid timestamp overflow
      self.expires_at = dur.days.from_now
    end
    @duration = dur if dur != 0
  end

  def duration
    return @duration if @duration
    return -1 if persisted? && expires_at.nil?
    return nil unless persisted?
    ((expires_at - Time.now) / 1.day).ceil
  end

  def humanized_duration
    return 'permanent' if expires_at == nil
    ApplicationController.helpers.distance_of_time_in_words(created_at, expires_at)
  end

  def humanized_expiration
    return 'never' if expires_at == nil
    ApplicationController.helpers.compact_time expires_at
  end

  def expire_days
    return 'never' if expires_at == nil
    ApplicationController.helpers.time_ago_in_words(expires_at)
  end

  def expired?
    expires_at != nil && expires_at < Time.now
  end

  def create_feedback
    user.feedback.create(category: "negative", body: "Banned #{expires_at.nil? ? 'permanently' : "for #{humanized_duration}"}.\n#{reason}")
  end

  def create_ban_mod_action
    ModAction.log(:user_ban, {duration: duration, reason: reason, user_id: user_id})
  end

  def create_ban_update_mod_action
    ModAction.log(:user_ban_update, { user_id: user_id, ban_id: id, expires_at: expires_at, expires_at_was: expires_at_before_last_save, reason: reason, reason_was: reason_before_last_save })
  end

  def create_unban_mod_action
    ModAction.log(:user_unban, {user_id: user_id})
  end

  def push_pubsub_ban
    push_pubsub("create")
  end

  def push_pubsub_update
    push_pubsub("update")
  end

  def push_pubsub_unban
    push_pubsub("delete")
  end

  module PubSubMethods
    def pubsub_hash(action)
      {
        action: action,
        ban: {
          id: id,
          user_id: user_id,
          banner_id: banner.id,
          expires_at: expires_at,
          reason: reason,
          ban_flags: ban_flags,
        },
      }
    end

    def push_pubsub(action)
      Cache.redis.publish("ban_updates", pubsub_hash(action).to_json)
    end
  end

  include PubSubMethods
end
