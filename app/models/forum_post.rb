# frozen_string_literal: true

class ForumPost < ApplicationRecord
  include UserWarnable
  simple_versioning
  attr_readonly :topic_id
  belongs_to_creator
  belongs_to_updater
  user_status_counter :forum_post_count
  belongs_to :topic, class_name: "ForumTopic"
  belongs_to :warning_user, class_name: "User", optional: true
  has_many :votes, class_name: "ForumPostVote"
  has_one :tag_alias
  has_one :tag_implication
  has_one :bulk_update_request
  before_validation :initialize_is_hidden, on: :create
  before_save :readd_tag_change_request_label, if: :will_save_change_to_body?
  after_create :update_topic_updated_at_on_create
  after_destroy :update_topic_updated_at_on_destroy
  normalizes :body, with: ->(body) { body.gsub("\r\n", "\n") }

  validates :body, presence: true
  validates :body, length: { minimum: 1, maximum: Danbooru.config.forum_post_max_size }
  validates :creator_id, presence: true

  validate :validate_topic_is_valid
  validate :validate_topic_can_access, on: :create
  validate :validate_topic_can_reply, if: -> { will_save_change_to_body? }
  validate :validate_creator_is_not_limited, on: :create

  after_save :delete_topic_if_original_post
  after_update(if: ->(rec) { !rec.saved_change_to_is_hidden? && rec.updater_id != rec.creator_id }) do |rec|
    ModAction.log(:forum_post_update, { forum_post_id: rec.id, forum_topic_id: rec.topic_id, user_id: rec.creator_id })
  end
  after_update(if: ->(rec) { rec.saved_change_to_is_hidden? }) do |rec|
    ModAction.log(rec.is_hidden ? :forum_post_hide : :forum_post_unhide, { forum_post_id: rec.id, forum_topic_id: rec.topic_id, user_id: rec.creator_id })
  end
  after_destroy do |rec|
    ModAction.log(:forum_post_delete, { forum_post_id: rec.id, forum_topic_id: rec.topic_id, user_id: rec.creator_id })
  end

  attr_accessor(:bypass_limits, :do_not_bump_topic)

  module AccessMethods
    ### Standard Permissions ###

    def can_access?(user = CurrentUser.user)
      return false if user.blank?
      return false unless topic&.can_access?(user)
      return true if user.is_staff?
      return true if user.id == creator_id
      return false if is_hidden?
      true
    end

    def can_edit?(user = CurrentUser.user)
      return false unless can_access?(user)
      return false unless user.is_member?
      return true if user.is_admin?
      return false if was_warned?
      return false if topic.is_locked? && !topic.can_lock?(user)
      return true if creator_id == user.id
      false
    end

    def can_hide?(user = CurrentUser.user)
      return false unless can_access?(user)
      return false unless user.is_member?
      return true if user.is_moderator?
      return false if was_warned?
      return false if votable?
      return true if user.id == creator_id
      false
    end

    def can_unhide?(user = CurrentUser.user)
      return false unless can_access?(user)
      return true if user.is_moderator?
      false
    end

    def can_destroy?(user = CurrentUser.user)
      return false unless can_access?(user)
      return true if user.is_admin?
      false
    end

    ### Warnable ###

    def can_warn?(user = CurrentUser.user)
      return false unless can_access?(user)
      return true if user.is_moderator?
      false
    end

    ### Model Specific ###

    def can_vote?(user = CurrentUser.user)
      return false unless can_access?(user)
      return false unless user.is_member?
      # Note that this does not check whether there is a valid votable request here.
      # Due to the explosive nature of queries involved, that check is done separately.
      true
    end
  end

  module SearchMethods
    def topic_title_matches(title)
      joins(:topic).merge(ForumTopic.search(title_matches: title))
    end

    def for_user(user_id)
      where("forum_posts.creator_id = ?", user_id)
    end

    def visible(user)
      active(user).permitted(user)
    end

    def permitted(user)
      q = joins(topic: :category).where("forum_categories.can_view <= ?", user.level)
      q = q.where("forum_topics.is_hidden = FALSE OR forum_topics.creator_id = ?", user.id) unless user.is_staff?
      q
    end

    def active(user)
      return all if user.is_staff?
      where("forum_posts.is_hidden = FALSE OR forum_posts.creator_id = ?", user.id)
    end

    # Posts per topic page. Fixed rather than the user's per_page setting:
    # topic pages, #topic_page_for and ForumTopic#last_page must all agree.
    def topic_page_size
      Danbooru.config.records_per_page
    end

    # The complement of .active: hidden posts the user cannot see.
    def hidden_from(user)
      return none if user.is_staff?
      where(is_hidden: true).where("forum_posts.creator_id IS DISTINCT FROM ?", user.id)
    end

    def search(params)
      q = super
      q = q.where_user(:creator_id, :creator, params)

      if params[:topic_id].present?
        q = q.where("forum_posts.topic_id = ?", params[:topic_id].to_i)
      end

      if params[:topic_title_matches].present?
        q = q.topic_title_matches(params[:topic_title_matches])
      end

      q = q.attribute_matches(:body, params[:body_matches])

      if params[:topic_category_id].present?
        q = q.joins(:topic).where("forum_topics.category_id = ?", params[:topic_category_id].to_i)
      end

      q = q.attribute_matches(:is_hidden, params[:is_hidden])

      q.apply_basic_order(params)
    end
  end

  module ValidationMethods
    def validate_topic_is_valid
      return true unless topic_id.present? && topic.blank?

      errors.add(:base, "Topic ID is invalid")
      false
    end

    def validate_topic_can_access
      return true if topic&.can_access?(creator)

      errors.add(:topic, "is restricted")
      false
    end

    def validate_topic_can_reply
      return true if topic&.can_reply?(new_record? ? creator : (updater || creator))

      errors.add(:topic, "does not allow replies")
      false
    end

    def validate_creator_is_not_limited
      return true if bypass_limits

      allowed = creator.can_forum_post_with_reason
      if allowed != true
        errors.add(:creator, User.throttle_reason(allowed))
        return false
      end
      true
    end
  end

  extend SearchMethods
  include AccessMethods
  include ValidationMethods

  def tag_change_request
    bulk_update_request || tag_alias || tag_implication
  end

  # AIBURs must be bulk loaded whenever more than one
  # forum post is displayed. Otherwise, this results
  # in N+3 database queries for every forum post.
  def votable?
    # Check if the association is already loaded.
    return true if association(:tag_alias).loaded? && tag_alias.present?
    return true if association(:tag_implication).loaded? && tag_implication.present?
    return true if association(:bulk_update_request).loaded? && bulk_update_request.present?

    # If it is not, look up tag change requests for this post.
    TagAlias.where(forum_post_id: id).exists? ||
      TagImplication.where(forum_post_id: id).exists? ||
      BulkUpdateRequest.where(forum_post_id: id).exists?
  end

  def vote_score_calculation
    return 0.to_d unless votable? && votes.exists?
    (votes.up.count - votes.down.count) / votes.count.to_d
  end

  def update_topic_updated_at_on_create
    if topic
      # need to do this to bypass the topic's original post from getting touched
      bump = do_not_bump_topic.to_s.truthy? ? "" : ", last_bumped_at = :now"
      ForumTopic.where(id: topic_id).update_all(["updater_id = :updater_id, response_count = response_count + 1, updated_at = :now#{bump}", { updater_id: CurrentUser.id, now: Time.now }])
      topic.response_count += 1
    end
  end

  def hide!
    update(is_hidden: true)
    update_topic_updated_at_on_hide
  end

  def unhide!
    update(is_hidden: false)
    update_topic_updated_at_on_hide
  end

  def update_topic_updated_at_on_hide
    max = ForumPost.where(:topic_id => topic.id, :is_hidden => false).order("updated_at desc").first
    if max
      ForumTopic.where(:id => topic.id).update_all(["updated_at = ?, updater_id = ?", max.updated_at, max.updater_id || CurrentUser.id])
    end
  end

  def update_topic_updated_at_on_destroy
    max = ForumPost.where(:topic_id => topic.id, :is_hidden => false).order("updated_at desc").first
    if max
      ForumTopic.where(:id => topic.id).update_all(["response_count = response_count - 1, updated_at = ?, updater_id = ?", max.updated_at, max.updater_id || CurrentUser.id])
      topic.response_count -= 1
    else
      ForumTopic.where(:id => topic.id).update_all("response_count = response_count - 1")
      topic.response_count -= 1
    end
  end

  def initialize_is_hidden
    self.is_hidden = false if is_hidden.nil?
  end

  # The page of the topic this post appears on for the user. Pages only contain
  # posts the user can see, so this differs between users. If the post itself is
  # hidden from the user, this is the page it would have been on.
  def topic_page_for(user = CurrentUser.user)
    count = ForumPost.where(topic_id: topic_id).active(user).where("forum_posts.id <= ?", id).count
    [(count / ForumPost.topic_page_size.to_f).ceil, 1].max
  end

  def is_original_post?(original_post_id = nil)
    if original_post_id
      return id == original_post_id
    else
      ForumPost.exists?(["id = ? and id = (select _.id from forum_posts _ where _.topic_id = ? order by _.id asc limit 1)", id, topic_id])
    end
  end

  def delete_topic_if_original_post
    if is_hidden? && is_original_post?
      topic.update_attribute(:is_hidden, true)
    end

    true
  end

  def readd_tag_change_request_label
    return if tag_change_request.blank?

    label = tag_change_request.dtext_label
    current_body = body.to_s
    return if current_body.lstrip.start_with?(label)
    normalized_body = current_body.sub(Regexp.new(Regexp.escape(label)), "").lstrip
    self.body = normalized_body.present? ? "#{label}\n\n#{normalized_body}" : label
  end

  def update_vote_score
    new_score = vote_score_calculation
    update_column(:vote_score, new_score)
  end

  def method_attributes
    super + %i[creator_name updater_name]
  end
end
