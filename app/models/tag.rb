# frozen_string_literal: true

class Tag < ApplicationRecord
  has_one :wiki_page, :foreign_key => "title", :primary_key => "name"
  has_one :artist, :foreign_key => "name", :primary_key => "name"
  has_one :antecedent_alias, -> {active}, :class_name => "TagAlias", :foreign_key => "antecedent_name", :primary_key => "name"
  has_many :consequent_aliases, -> {active}, :class_name => "TagAlias", :foreign_key => "consequent_name", :primary_key => "name"
  has_many :antecedent_implications, -> {active}, :class_name => "TagImplication", :foreign_key => "antecedent_name", :primary_key => "name"
  has_many :consequent_implications, -> {active}, :class_name => "TagImplication", :foreign_key => "consequent_name", :primary_key => "name"
  has_many :tag_subscriptions, dependent: :delete_all

  validates :name, uniqueness: true, tag_name: true, on: :create
  validates :name, length: { in: 1..100 }
  validates :category, numericality: { only_integer: true }
  validates :category, inclusion: { in: TagCategory::CATEGORY_IDS }
  validate :user_can_create_tag?, on: :create
  validate :user_can_change_category?, if: :category_changed?
  validate :category_is_invalid_while_aliased_to_invalid_tag, if: :category_changed?

  before_save :update_category, if: :category_changed?
  after_destroy :log_destroy

  attr_accessor :from_wiki

  class CategoryMapping
    TagCategory::ENUM_MAPPING.each do |value, category|
      define_method(category) do
        value
      end
    end

    def regexp
      @regexp ||= Regexp.compile(TagCategory::MAPPING.keys.sort_by { |x| -x.length }.join("|"))
    end

    def value_for(string)
      TagCategory::MAPPING[string.to_s.downcase] || 0
    end
  end

  module LogMethods
    def log_destroy
      ModAction.log(:tag_destroy, { name: name })
    end
  end

  module CountMethods
    extend ActiveSupport::Concern

    module ClassMethods
      def increment_post_counts(tag_names)
        return if tag_names.empty?

        Tag.where(name: tag_names).order(:name).lock("FOR UPDATE").pluck(1)
        Tag.where(name: tag_names).update_all("post_count = post_count + 1")
      end

      def decrement_post_counts(tag_names)
        return if tag_names.empty?

        Tag.where(name: tag_names).order(:name).lock("FOR UPDATE").pluck(1)
        Tag.where(name: tag_names).update_all("post_count = post_count - 1")
      end

      def clean_up_negative_post_counts!
        Tag.where("post_count < 0").find_each do |tag|
          tag_alias = TagAlias.where("status in ('active', 'processing') and antecedent_name = ?", tag.name).first
          tag.fix_post_count
          if tag_alias
            tag_alias.consequent_tag.fix_post_count
          end
        end
      end
    end

    def post_count_from_opensearch
      Post.tag_match(name, resolve_aliases: false).count_only
    end

    # Returns an authoritative post count from the database.
    # NOTE: this query is extraordinarily expensive. It cannot be used in anything directly
    # user-facing. The only reasonable use case is a background job that is fixing post counts
    # for tags that have drifted out of sync.
    def post_count_from_db
      Post.undeleted.sql_raw_tag_match(name).count
    end

    def fix_post_count
      update_column(:post_count, post_count_from_db)
    end
  end

  module CategoryMethods
    module ClassMethods
      def categories
        @category_mapping ||= CategoryMapping.new
      end

      def category_for(tag_name)
        Cache.fetch("tc:#{tag_name}") do
          category_for!(tag_name).to_i
        end
      end

      def category_for!(tag_name)
        Tag.where(name: tag_name).pick(:category)
      end

      def categories_for(tag_names, disable_cache: false)
        if disable_cache
          tag_cats = {}
          Tag.where(name: Array(tag_names)).select([:id, :name, :category]).find_each do |tag|
            tag_cats[tag.name] = tag.category
          end
          tag_cats
        else
          found = Cache.read_multi(Array(tag_names), "tc")
          not_found = tag_names - found.keys
          if not_found.count > 0
            # Is multi_write worth it here? Normal usage of this will be short put lists and then never touched.
            Tag.where(name: not_found).select([:id, :name, :category]).find_each do |tag|
              Cache.write("tc:#{tag.name}", tag.category)
              found[tag.name] = tag.category
            end
          end
          found
        end
      end

      def category_for_value(value)
        TagCategory::REVERSE_MAPPING.fetch(value, "unknown category").capitalize
      end
    end

    def self.included(m)
      m.extend(ClassMethods)
    end

    def category_name
      @category_name ||= TagCategory::REVERSE_MAPPING[category]
    end

    def update_category_post_counts!
      Post.with_timeout(30_000, nil) do
        Post.sql_raw_tag_match(name).find_each do |post|
          post.set_tag_counts(disable_cache: false)
          args = TagCategory::CATEGORIES.to_h { |x| ["tag_count_#{x}", post.send("tag_count_#{x}")] }.update("tag_count" => post.tag_count)
          Post.where(:id => post.id).update_all(args)
          post.update_index
        end
      end
    end

    def update_category_post_counts
      UpdateTagCategoryJob.perform_async(id)
    end

    def update_category_cache
      Cache.write("tc:#{name}", category, expires_in: 3.hours)
    end

    def user_can_change_category?
      cat = TagCategory::REVERSE_MAPPING[category]
      if !(CurrentUser.is_system? || CurrentUser.is_admin?) && TagCategory::ADMIN_ONLY_MAPPING[cat]
        errors.add(:category,  "can only used by admins")
        return false
      end
      if cat == "lore"
        unless name =~ /\A.*_\(lore\)\z/
          errors.add(:category, "can only be applied to tags that end with '_(lore)'")
          return false
        end
      end
    end

    def aliased_to_invalid_tag?
      TagAlias.active.where(antecedent_name: name, consequent_name: Danbooru.config.invalid_tag_name).exists?
    end

    def category_is_invalid_while_aliased_to_invalid_tag
      return if new_record? || category == Tag.categories.invalid
      return unless aliased_to_invalid_tag?
      errors.add(:category, "must be invalid while aliased to #{Danbooru.config.invalid_tag_name}")
    end

    def update_category
      update_category_cache
      write_category_change_entry unless new_record?
      update_category_post_counts unless new_record?
    end

    def write_category_change_entry
      TagTypeVersion.create(creator_id: CurrentUser.id,
                            tag_id: id,
                            old_type: category_was.to_i,
                            new_type: category.to_i,
                            is_locked: is_locked?)
    end
  end

  module NameMethods
    def normalize_name(name)
      name.to_s.unicode_normalize(:nfc).downcase.strip.tr(" ", "_").to_s
    end

    def find_by_normalized_name(name)
      find_by_name(normalize_name(name))
    end

    def find_by_name_list(names)
      names = names.map {|x| [normalize_name(x), nil]}.to_h
      existing = Tag.where(name: names.keys).to_a
      existing.each do |x|
        names[x.name] = x
      end
      names
    end

    def find_or_create_by_name_list(names, creator: CurrentUser.user)
      names = names.map {|x| normalize_name(x)}
      names = names.map do |x|
        if x =~ /\A(#{categories.regexp}):(.+)\Z/
          [$2, $1]
        else
          [x, nil]
        end
      end.to_h

      existing = Tag.where(name: names.keys).to_a
      existing.each do |tag|
        cat = names[tag.name]
        category_id = categories.value_for(cat)
        if cat && category_id != tag.category
          if tag.category_editable_by_implicit?(creator)
            tag.update(category: category_id)
          else
            tag.errors.add(:category, "cannot be changed implicitly through a tag prefix")
          end
        end
        names.delete(tag.name)
      end

      names.each do |name, cat|
        existing << Tag.new.tap do |t|
          t.name = name
          t.category = categories.value_for(cat)
          t.save
        end
      end
      existing
    end

    def find_or_create_by_name(name, creator: CurrentUser.user)
      name = normalize_name(name)
      category = nil

      if name =~ /\A(#{categories.regexp}):(.+)\Z/
        category = $1
        name = $2
      end

      tag = find_by_name(name)

      if tag
        if category
          category_id = categories.value_for(category)
            # in case a category change hasn't propagated to this server yet,
            # force an update the local cache. This may get overwritten in the
            # next few lines if the category is changed.
            tag.update_category_cache

          unless category_id == tag.category
            if tag.category_editable_by_implicit?(creator)
              tag.update(category: category_id)
            else
              tag.errors.add(:category, "cannot be changed implicitly through a tag prefix")
            end
          end
        end

        tag
      else
        Tag.new.tap do |t|
          t.name = name
          t.category = categories.value_for(category)
          t.save
        end
      end
    end
  end

  module RelationMethods
    def update_related
      return unless should_update_related?

      self.related_tags = RelatedTagCalculator.calculate_from_sample_to_array(name).join(" ")
      self.related_tags_updated_at = Time.now
      save

      TagPostCountJob.perform_async(id) if post_count > 20 && rand(post_count) <= 1
    rescue ActiveRecord::StatementInvalid
    end

    def update_related_if_outdated
      if Cache.fetch("urt:#{name}").nil? && should_update_related?
        TagUpdateRelatedJob.perform_async(id)
        Cache.write("urt:#{name}", true, expires_in: 10.minutes) # mutex to prevent redundant updates
      end
    end

    def related_cache_expiry
      base = Math.sqrt([post_count, 0].max)
      if base > 24 * 30
        24 * 30
      elsif base < 24
        24
      else
        base
      end
    end

    def should_update_related?
      related_tags.blank? || related_tags_updated_at.blank? || related_tags_updated_at < related_cache_expiry.hours.ago
    end

    def related_tag_array
      update_related_if_outdated
      related_tags.to_s.split(/ /).in_groups_of(2)
    end
  end

  module SearchMethods
    def empty
      where("tags.post_count <= 0")
    end

    def nonempty
      where("tags.post_count > 0")
    end

    # ref: https://www.postgresql.org/docs/current/static/pgtrgm.html#idm46428634524336
    def order_similarity(name)
      # trunc(3 * sim) reduces the similarity score from a range of 0.0 -> 1.0 to just 0, 1, or 2.
      # This groups tags first by approximate similarity, then by largest tags within groups of similar tags.
      order(Arel.sql("trunc(3 * similarity(name, #{connection.quote(name)})) DESC"), "post_count DESC", "name DESC")
    end

    # ref: https://www.postgresql.org/docs/current/static/pgtrgm.html#idm46428634524336
    def fuzzy_name_matches(name)
      where("tags.name % ?", name)
    end

    def name_matches(name)
      where("tags.name LIKE ? ESCAPE E'\\\\'", normalize_name(name).to_escaped_for_sql_like)
    end

    def search(params)
      q = super

      if params[:fuzzy_name_matches].present?
        q = q.fuzzy_name_matches(params[:fuzzy_name_matches])
      end

      if params[:name_matches].present?
        q = q.name_matches(params[:name_matches])
      end

      if params[:name].present?
        q = q.where(name: normalize_name(params[:name]).split(","))
      end

      if params[:category].present?
        category_ids = params[:category].split(",").first(Danbooru.config.max_per_page).grep(/^\d+$/)
        q = q.where(category: category_ids)
      end

      if params[:hide_empty].nil? || params[:hide_empty].to_s.truthy?
        q = q.where("post_count > 0")
      end

      if params[:has_wiki].to_s.truthy?
        q = q.joins(:wiki_page) # INNER JOIN only returns rows where the joined table has a matching row
      elsif params[:has_wiki].to_s.falsy?
        q = q.left_joins(:wiki_page).where("wiki_pages.id": nil)
      end

      if params[:has_artist].to_s.truthy?
        q = q.joins(:artist)
      elsif params[:has_artist].to_s.falsy?
        q = q.left_joins(:artist).where("artists.id": nil)
      end

      q = q.attribute_matches(:is_locked, params[:is_locked])

      case params[:order]
      when "name"
        q = q.order(:name)
      when "name_desc"
        q = q.order(name: :desc)
      when "count_asc"
        q = q.order(post_count: :asc, name: :asc)
      when "similarity"
        q = q.order_similarity(params[:fuzzy_name_matches]) if params[:fuzzy_name_matches].present?
      when "id_asc"
        q = q.order(id: :asc)
      when "id_desc", "date"
        q = q.order(id: :desc)
      else
        q = q.order(post_count: :desc, name: :asc)
      end

      q
    end
  end

  def category_editable_by_implicit?(user)
    return false unless user.is_staff?
    return false if is_locked?
    return false if post_count >= Danbooru.config.tag_type_change_cutoff
    true
  end

  def category_editable_by?(user)
    return true if user.is_admin?
    return false if is_locked?
    return false if TagCategory::ADMIN_ONLY_MAPPING[TagCategory::REVERSE_MAPPING[category]]
    return true if post_count < Danbooru.config.tag_type_change_cutoff
    false
  end

  def user_can_create_tag?
    if name =~ /\A.*_\(lore\)\z/ && !CurrentUser.user.is_admin?
      errors.add(:base, "Can not create lore tags unless admin")
      errors.add(:name, "is invalid")
      return false
    end
    true
  end

  def deletable_by?(user)
    user.is_bd_staff?
  end

  include LogMethods
  include CountMethods
  include CategoryMethods
  extend NameMethods
  include RelationMethods
  extend SearchMethods
end
