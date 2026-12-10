# frozen_string_literal: true

class Comment < ApplicationRecord
  RECENT_COUNT = 6
  # Body searches only consider the newest this many matches
  BODY_SEARCH_WINDOW = 1_000
  # Maintained by a database trigger, and only read by full-text search
  self.ignored_columns += %w[body_tsv]
  include UserWarnable
  simple_versioning
  belongs_to_creator
  belongs_to_updater
  normalizes :body, with: ->(body) { body.gsub("\r\n", "\n") }
  validate :validate_post_exists, on: :create
  validate :validate_creator_is_not_limited, on: :create
  validate :post_not_comment_locked, on: :create
  validates :body, presence: { message: "has no content" }
  validates :body, length: { minimum: 1, maximum: Danbooru.config.comment_max_size }

  after_create :refresh_post_public_comment_count
  after_create :update_last_commented_at_on_create
  after_update :refresh_post_public_comment_count, if: :saved_change_to_is_hidden?
  after_destroy :refresh_post_public_comment_count
  after_destroy :update_last_commented_at_on_destroy
  after_save :update_last_commented_at_on_destroy, if: ->(rec) { rec.is_hidden? && rec.saved_change_to_is_hidden? }

  # After commit, so the async IndexUpdateJob can't read the post before these changes land.
  after_commit :reindex_post, if: -> { previously_new_record? || destroyed? || saved_change_to_is_hidden? }
  after_create_commit :enqueue_automod_create_check
  after_update_commit :enqueue_automod_update_check, if: :saved_change_to_body?

  after_update(if: ->(rec) { !rec.saved_change_to_is_hidden? && CurrentUser.id != rec.creator_id }) do |rec|
    ModAction.log(:comment_update, { comment_id: rec.id, user_id: rec.creator_id })
  end
  after_destroy do |rec|
    ModAction.log(:comment_delete, { comment_id: rec.id, user_id: rec.creator_id })
  end
  after_save(if: ->(rec) { rec.saved_change_to_is_hidden? && CurrentUser.id != rec.creator_id }) do |rec|
    action = rec.is_hidden? ? :comment_hide : :comment_unhide
    ModAction.log(action, { comment_id: rec.id, user_id: rec.creator_id })
  end

  user_status_counter :comment_count
  belongs_to :post, counter_cache: :comment_count
  belongs_to :warning_user, class_name: "User", optional: true
  has_many :votes, class_name: "CommentVote", dependent: :destroy

  scope :deleted, -> { where(is_hidden: true) }
  scope :undeleted, -> { where(is_hidden: false) }
  scope :stickied, -> { where(is_sticky: true) }

  module SearchMethods
    # NOTE: Ensure that logic here matches that in AccessMethods

    # ============================== #
    # ===== Visibility Methods ===== #
    # ============================== #

    # Authorization check: comments that the user has permission to see.
    def accessible(user = CurrentUser.user, bypass_user_settings: false)
      conditions = []
      arguments = []

      # 1. Visibility: not hidden or created by the user themselves
      if user.is_logged_out? || !(user.show_hidden_comments? || bypass_user_settings)
        conditions << "comments.is_hidden = false"
      elsif !user.is_staff?
        conditions << "(comments.is_hidden = false OR comments.creator_id = ?)"
        arguments << user.id
      end

      # 2. Disabled posts: non-staff cannot see any comments
      # TODO: Rethink this approach if we reach 100+ posts with comments disabled
      # As of November 2025, there are only 7 such posts.
      unless user.is_staff?
        disabled_post_ids = SearchMethods.comment_disabled_post_ids
        unless disabled_post_ids.empty?
          conditions << "(comments.post_id NOT IN (?) OR comments.is_sticky = true)"
          arguments << disabled_post_ids
        end
      end

      # If no conditions were added (staff with show_hidden_comments? enabled), return unfiltered relation.
      return all if conditions.empty?
      where(conditions.join(" AND "), *arguments)
    end

    # Score filtering: comments that meet the user's score threshold or are sticky.
    def above_threshold(user = CurrentUser.user)
      where("comments.is_sticky = true OR comments.score >= ?", user.comment_threshold)
    end

    # Score filtering: inverse of visible
    def below_threshold(user = CurrentUser.user)
      where("comments.is_sticky = false AND comments.score < ?", user.comment_threshold)
    end

    def self.comment_disabled_post_ids
      Rails.cache.fetch("comment_disabled_post_ids", expires_in: 1.hour) do
        Post.where(is_comment_disabled: true).pluck(:id)
      end
    end

    def self.clear_comment_disabled_cache
      Rails.cache.delete("comment_disabled_post_ids")
    end

    # ============================== #
    # ======= Search Methods ======= #
    # ============================== #

    def body_search_windowed?(params)
      params[:body_matches].present? && params[:body_matches].exclude?("*")
    end

    def search(params)
      q = super.includes(:creator).includes(:updater).includes(:post)
      q = q.accessible(CurrentUser.user, bypass_user_settings: params[:id].present?)
      creator_filter_applied = false

      # Body search: resolve the newest matching IDs once, so the page and count queries don't repeat the full-text scan
      if body_search_windowed?(params)
        search_term = params[:body_matches].strip.gsub(/\s+/, " ")

        # Advanced search uses websearch_to_tsquery, otherwise loose word search
        mode = params[:advanced_search] ? :websearch : :plain
        subquery = Comment
                   .unscoped
                   .select(:id)
                   .tsquery_matches("body", search_term, mode: mode, vector_column: "comments.body_tsv", fallback_index: false)

        # Search by creator, if specified
        Comment.with_resolved_user_ids(:creator, params) do |user_ids|
          subquery = subquery.where(creator_id: user_ids)
          creator_filter_applied = true if user_ids.present?
        end

        ids = subquery.order(created_at: :desc).limit(BODY_SEARCH_WINDOW).pluck(:id)
        q = ids.empty? ? q.none : q.where("comments.id IN (?)", ids)
      else
        q = q.attribute_matches(:body, params[:body_matches])
      end

      if params[:post_id].present?
        q = q.where("post_id in (?)", params[:post_id].split(",").map { |id| ParseValue.safe_id(id) })
      end

      if params[:post_tags_match].present?
        q = q.post_tags_match(params[:post_tags_match])
      end

      with_resolved_user_ids(:post_note_updater, params) do |user_ids|
        q = q.where(post_id: NoteVersion.select(:post_id).where(updater_id: user_ids))
      end

      q = q.where_user(:creator_id, :creator, params) unless creator_filter_applied

      if params[:ip_addr].present?
        q = q.where("creator_ip_addr <<= ?", params[:ip_addr])
      end

      q = q.attribute_matches(:is_hidden, params[:is_hidden])
      q = q.attribute_matches(:is_sticky, params[:is_sticky])
      q = q.attribute_matches(:do_not_bump_post, params[:do_not_bump_post])

      case params[:order]
      when "post_id", "post_id_desc"
        q = q.order("comments.post_id DESC, comments.created_at DESC")
      when "score", "score_desc"
        q = q.order("comments.score DESC, comments.created_at DESC")
      when "updated_at", "updated_at_desc"
        q = q.order("comments.updated_at DESC")
      else
        # Force a better query plan
        if %i[body_matches creator_name creator_id].any? { |key| params[key].present? }
          q = q.order(created_at: :desc)
        else
          q = q.apply_basic_order(params)
        end
      end

      q.where_user(:"posts.uploader_id", :poster, params) do |condition, _ids|
        condition = condition.joins(:post)
        # Force a better query plan by ordering by created_at
        condition.reorder("comments.created_at desc")
      end
    end

    def post_tags_match(query)
      where(post_id: Post.tag_match_sql(query).order(id: :desc).limit(300))
    end

    # ============================== #
    # ======= Other Methods ======== #
    # ============================== #

    def for_creator(user_id)
      user_id.present? ? where("creator_id = ?", user_id) : none
    end

    def recent
      reorder("comments.id desc").limit(RECENT_COUNT)
    end
  end

  module AccessMethods
    # NOTE: Ensure that logic here matches that in SearchMethods

    # Authorization check: user has permission to see this comment
    def is_accessible?(user = CurrentUser.user, bypass_user_settings: false)
      # 1. Visibility: not hidden or created by the user themselves
      if user.is_logged_out? || !(user.show_hidden_comments? || bypass_user_settings)
        return false if is_hidden?
      elsif !user.is_staff?
        return false if is_hidden? && creator_id != user.id
      end

      # 2. Disabled posts: non-staff cannot see any comments
      return false if !user.is_staff? && SearchMethods.comment_disabled_post_ids.include?(post_id)

      true
    end

    # Score filtering: comments that meet the user's score threshold or are sticky.
    def is_above_threshold?(user = CurrentUser.user)
      is_sticky? || score >= user.comment_threshold
    end

    # Score filtering: inverse of visible
    def is_below_threshold?(user = CurrentUser.user)
      !is_sticky? && score < user.comment_threshold
    end

    def can_reply?(user = CurrentUser.user)
      return false unless user.is_member?
      return false if is_sticky?
      return false if (post&.is_comment_locked? || post&.is_comment_disabled?) && !user.is_moderator?
      true
    end

    def can_edit?(user = CurrentUser.user)
      return false unless user.is_member?
      return true if user.is_admin?
      return false if (post&.is_comment_locked? || post&.is_comment_disabled?) && !user.is_moderator?
      return false if was_warned?
      creator_id == user.id
    end

    def can_hide?(user = CurrentUser.user)
      return false unless user.is_member?
      return true if user.is_moderator?
      return false if was_warned? || post&.is_comment_disabled?
      user.id == creator_id
    end
  end

  module VoteMethods
    extend ActiveSupport::Concern

    module ClassMethods
      # Bulk-populate the user's vote score for a collection of comments so that
      # subsequent `vote_by(user_id)` calls return without hitting the DB.
      def preload_vote_by!(comments, user_id)
        comments = Array.wrap(comments).compact
        return if comments.empty? || user_id.blank?

        scores = CommentVote.where(user_id: user_id, comment_id: comments.map(&:id)).pluck(:comment_id, :score).to_h
        comments.each { |comment| comment.preset_vote_by(user_id, scores.fetch(comment.id, 0)) }
      end
    end

    def preset_vote_by(user_id, score)
      @vote_by_cache ||= {}
      @vote_by_cache[user_id] = score
    end

    # Returns -1, 0, or 1. A missing or locked CommentVote both yield 0.
    def vote_by(user_id = CurrentUser.id)
      return 0 if user_id.blank?
      cached = @vote_by_cache&.[](user_id)
      return cached unless cached.nil?
      CommentVote.where(user_id: user_id, comment_id: id).pick(:score) || 0
    end
  end

  extend SearchMethods
  include AccessMethods
  include VoteMethods

  def validate_post_exists
    errors.add(:post, "must exist") unless Post.exists?(post_id)
  end

  def validate_creator_is_not_limited
    allowed = creator.can_comment_with_reason
    if allowed != true
      errors.add(:creator, User.throttle_reason(allowed))
      return false
    end
    true
  end

  def post_not_comment_locked
    return if CurrentUser.is_moderator?
    post = Post.find_by(id: post_id)
    return if post.blank?
    errors.add(:base, "Post has comments locked") if post.is_comment_locked?
    errors.add(:base, "Post has comments disabled") if post.is_comment_disabled?
  end

  def refresh_post_public_comment_count
    Post.refresh_public_comment_counts(post_id)
  end

  def reindex_post
    Post.find_by(id: post_id)&.update_index
  end

  def update_last_commented_at_on_create
    post = Post.find(post_id)
    return unless post
    post.update_column(:last_commented_at, created_at)
    if Comment.where("post_id = ?", post_id).count <= Danbooru.config.comment_threshold && !do_not_bump_post?
      post.update_column(:last_comment_bumped_at, created_at)
    end
    true
  end

  def update_last_commented_at_on_destroy
    post = Post.find(post_id)
    return unless post
    other_comments = Comment.where("post_id = ? and id <> ?", post_id, id).order("id DESC")
    if other_comments.count == 0
      post.update_columns(last_commented_at: nil)
    else
      post.update_columns(last_commented_at: other_comments.first.created_at)
    end

    other_comments = other_comments.where("do_not_bump_post = FALSE")
    if other_comments.count == 0
      post.update_columns(last_comment_bumped_at: nil)
    else
      post.update_columns(last_comment_bumped_at: other_comments.first.created_at)
    end
    true
  end

  def method_attributes
    super + %i[creator_name updater_name]
  end

  def hide!
    update(is_hidden: true)
  end

  def unhide!
    update(is_hidden: false)
  end

  private

  def enqueue_automod_create_check
    AutomodCheckJob.perform_async(id)
  end

  def enqueue_automod_update_check
    AutomodCheckJob.perform_async(id)
  end
end
