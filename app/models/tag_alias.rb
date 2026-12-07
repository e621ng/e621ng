# frozen_string_literal: true

class TagAlias < TagRelationship
  has_many :tag_rel_undos, as: :tag_rel

  after_save :create_mod_action
  validates :antecedent_name, uniqueness: { conditions: -> { duplicate_relevant } }, unless: :is_deleted?
  validates :antecedent_name, tag_name: { disable_secondary_validations: true, disable_ascii_check: true }, if: :antecedent_name_changed?
  validate :absence_of_transitive_relation, unless: :is_deleted?
  validate :antecedent_is_not_site_required, if: :antecedent_name_changed?

  module ApprovalMethods
    def approve!(update_topic: true, approver: CurrentUser.user)
      CurrentUser.scoped(approver) do
        update(status: "queued", approver_id: approver.id)
        TagAliasJob.perform_async(id, update_topic)
      end
    end

    def undo!(undoer: CurrentUser.user, update_topic: true)
      TagAliasUndoJob.perform_async(id, update_topic, undoer.id)
    end
  end

  module ForumMethods
    def forum_updater
      @forum_updater ||= begin
        post = if forum_topic
                 forum_post || forum_topic.posts.where("body like ?", TagAliasRequest.command_string(antecedent_name, consequent_name, id) + "%").last
               else
                 nil
               end
        ForumUpdater.new(
            forum_topic,
            forum_post: post,
            expected_title: TagAliasRequest.topic_title(antecedent_name, consequent_name),
            skip_update: !TagRelationship::SUPPORT_HARD_CODED
        )
      end
    end
  end

  module TransitiveChecks
    extend ActiveSupport::Concern

    class_methods do
      def preload_transitives(records)
        records = records.to_a
        return if records.empty?

        antecedent_names = records.map(&:antecedent_name).uniq
        antecedent_names_set = antecedent_names.to_set

        bulk_aliases = TagAlias.duplicate_relevant
                               .where(consequent_name: antecedent_names)
                               .group_by(&:consequent_name)

        impl_base = TagImplication.duplicate_relevant
        raw_implications = impl_base
                           .where(antecedent_name: antecedent_names)
                           .or(impl_base.where(consequent_name: antecedent_names))
                           .to_a

        implications_by_name = Hash.new { |h, k| h[k] = [] }
        raw_implications.each do |ti|
          implications_by_name[ti.antecedent_name] << ti if antecedent_names_set.include?(ti.antecedent_name)
          if ti.consequent_name != ti.antecedent_name && antecedent_names_set.include?(ti.consequent_name)
            implications_by_name[ti.consequent_name] << ti
          end
        end

        records.each do |record|
          next if record.instance_variable_defined?(:@transitives)

          name = record.antecedent_name
          transitives = []

          (bulk_aliases[name] || []).each do |ta|
            transitives << [:alias, ta, ta.antecedent_name, ta.consequent_name, record.consequent_name]
          end

          (implications_by_name[name] || []).each do |ti|
            if ti.antecedent_name == name
              transitives << [:implication, ti, ti.antecedent_name, ti.consequent_name, record.consequent_name, ti.consequent_name]
            else
              transitives << [:implication, ti, ti.antecedent_name, ti.consequent_name, ti.antecedent_name, record.consequent_name]
            end
          end

          record.instance_variable_set(:@transitives, transitives)
          record.instance_variable_set(:@has_transitives, transitives.any?)
        end
      end
    end

    def list_transitives
      return @transitives if @transitives
      @transitives = []
      aliases = TagAlias.duplicate_relevant.where("consequent_name = ?", antecedent_name)
      aliases.each do |ta|
        @transitives << [:alias, ta, ta.antecedent_name, ta.consequent_name, consequent_name]
      end

      implications = TagImplication.duplicate_relevant.where("antecedent_name = ? or consequent_name = ?", antecedent_name, antecedent_name)
      implications.each do |ti|
        if ti.antecedent_name == antecedent_name
          @transitives << [:implication, ti, ti.antecedent_name, ti.consequent_name, consequent_name, ti.consequent_name]
        else
          @transitives << [:implication, ti, ti.antecedent_name, ti.consequent_name, ti.antecedent_name, consequent_name]
        end
      end

      @transitives
    end

    def has_transitives
      return @has_transitives if instance_variable_defined?(:@has_transitives)
      @has_transitives = list_transitives.any?
    end
  end

  include ApprovalMethods
  include ForumMethods
  include TransitiveChecks

  concerning :EmbeddedText do
    class_methods do
      def embedded_pattern
        /\[ta:(?<id>\d+)\]/m
      end
    end
  end

  def self.to_aliased_with_originals(names)
    names = Array(names).map(&:to_s)
    return {} if names.empty?
    preloaded = RequestStore[:preloaded_tag_aliases] || {}
    missing = names.reject { |tag| preloaded.key?(tag) }
    aliases = missing.empty? ? {} : active.where(antecedent_name: missing).to_h { |ta| [ta.antecedent_name, ta.consequent_name] }
    names.index_with { |tag| preloaded.fetch(tag, tag) }.merge(aliases)
  end

  # Resolves `names` in one query up front so callers parsing many queries in the block
  # (saved-search badges) don't look aliases up once per query. Unlisted names still hit the DB.
  def self.with_preloaded(names)
    previous = RequestStore[:preloaded_tag_aliases]
    names = Array(names).map(&:to_s).uniq
    RequestStore[:preloaded_tag_aliases] = (previous || {}).merge(names.empty? ? {} : to_aliased_with_originals(names))
    yield
  ensure
    RequestStore[:preloaded_tag_aliases] = previous
  end

  def self.to_aliased(names)
    TagAlias.to_aliased_with_originals(names).values
  end

  def self.to_aliased_query(query, overrides: nil, comments: false)
    query = query.dup
    # Remove tag types (newline syntax)
    query.gsub!(/(^| )(-)?(#{TagCategory::MAPPING.keys.sort_by { |x| -x.size }.join('|')}):([\S])/i, '\1\2\4')
    # Remove tag types (comma syntax)
    query.gsub!(/, (-)?(#{TagCategory::MAPPING.keys.sort_by { |x| -x.size }.join('|')}):([\S])/i, ', \1\3')

    lines = query.downcase.split("\n")
    processed = []
    lookup = []

    lines.each do |line|
      content = { tags: [] }
      if line.strip.empty?
        processed << content
        next
      end

      # Remove comments
      comment = line.match(/(?: |^)#(.*)/)
      unless comment.nil?
        content[:comment] = comment[1].strip
        line = line.delete_suffix("##{comment[1]}")
      end

      # Process tags
      line.split.compact_blank.map do |tag|
        data = {
          opt: tag.match(/^-?~/),
          neg: tag.match(/^~?-/),
          tag: tag.gsub(/^[-~]{1,}/, ""),
        }

        # ex. only - or ~ surrounded by spaces
        next if data[:tag].empty?

        content[:tags] << data
        lookup << data[:tag]
      end

      processed << content
    end

    # Look up the aliases
    aliases = to_aliased_with_originals(lookup.uniq)
    aliases.merge!(overrides) if overrides

    # Rebuild the blacklist text
    output = processed.map do |line|
      output_line = line[:tags].map do |data|
        (data[:opt] ? "~" : "") + (data[:neg] ? "-" : "") + (aliases[data[:tag]] || data[:tag])
      end
      output_line << "# #{line[:comment]}" if comments && !line[:comment].nil?

      output_line.uniq.join(" ")
    end

    # TODO: This causes every empty line except for the very first one will get stripped.
    # At the end of the day, it's not a huge deal.
    output.uniq.join("\n")
  end

  # Locked tags and user blacklists are deliberately not undone. Once the
  # alias has rewritten them, an occurrence of the consequent tag can no longer
  # be told apart from one the user put there on purpose. As a consequence,
  # posts with the consequent tag in their locked_tags will have it re-added
  # by apply_locked_tags when they are next saved.
  #
  # Tags that processing pulled in through the consequent's implications are
  # removed along with it (unless another tag on the post still implies them).
  # A user manually re-adding such a tag between approval and undo is
  # indistinguishable from the auto-add and gets reverted too.
  def process_undo!(update_topic: true, undoer: nil)
    side_effects = validate_undoable!.undo_data

    CurrentUser.scoped(undoer || approver) do
      update!(status: "pending")
      update_posts_undo
      restore_relationships_undo(side_effects["relationships"])
      restore_category_undo(side_effects["category_change"])
      Array(side_effects["antecedent_category_changes"]).each { |change| restore_category_undo(change) }
      restore_artist_undo(side_effects["artist_change"])
      forum_updater.update(retirement_message, "UNDONE") if update_topic
      ModAction.log(:tag_alias_undo, { alias_id: id, alias_desc: mod_action_description })
    end
    tag_rel_undos.where(applied: false).update_all(applied: true)
  end

  # Returns the side effects record on success.
  def validate_undoable!
    unless valid?
      raise UndoError, errors.full_messages.join("; ")
    end
    # "pending" is allowed so a retried job can resume an undo that failed
    # partway through; a never-processed pending alias has no unapplied undo
    # rows and is refused below.
    unless is_active? || is_errored? || is_pending?
      raise UndoError, "This tag alias cannot be undone while it is \"#{status}\"; if a processing job died, set the status to an error first."
    end

    # Filtered in SQL so the posts chunks are never loaded into Ruby; only the
    # small side effects record is materialized.
    undos = tag_rel_undos.unapplied
    raise UndoError, "No unapplied undo information exists for this tag alias." unless undos.exists?
    raise UndoError, "This tag alias cannot be undone: its undo data predates undo support." if undos.legacy_format.exists?

    side_effects = undos.side_effects_records.order(:id).first
    raise UndoError, "This tag alias cannot be undone: the side effects record is missing from its undo data." if side_effects.nil?

    recorded = side_effects.undo_data["alias"]
    if recorded["antecedent_name"] != antecedent_name || recorded["consequent_name"] != consequent_name
      raise UndoError, "This tag alias cannot be undone: it was #{recorded['antecedent_name']} -> #{recorded['consequent_name']} when processed, but is now #{antecedent_name} -> #{consequent_name}."
    end

    side_effects
  end

  def update_posts_undo
    Thread.current[:skip_post_index_update] = true
    Post.without_timeout do
      tag_rel_undos.where(applied: false).select(&:posts_chunk?).each do |tu|
        added = tu.undo_data["added"]
        Post.where(id: tu.post_ids).find_each do |post|
          post.with_lock do
            # The post was edited since the alias was processed and no longer
            # carries the consequent tag; don't fight that decision.
            next unless post.tag_array.include?(consequent_name)
            # Remove whatever of the recorded added set (the consequent plus
            # the tags its implications pulled in) is still present; a tag
            # still implied by another tag on the post gets re-added by
            # normalize_tags during this same save.
            to_remove = added[post.id.to_s] & post.tag_array
            post.do_not_version_changes = true
            post.tag_string_diff = (to_remove.map { |tag| "-#{tag}" } << antecedent_name).join(" ")
            post.save
          end
        end
        tu.update!(applied: true)
      end
    end
    TagAliasFinalizeJob.perform_async(id)
  ensure
    Thread.current[:skip_post_index_update] = false
  end

  def restore_relationships_undo(relationships)
    (relationships || []).each do |data|
      next unless data["class"].in?(%w[TagAlias TagImplication])

      rel = data["class"].constantize.find_by(id: data["id"])
      # process! rewrote whichever side matched our antecedent to point at our consequent.
      moved_antecedent = data["antecedent_name"] == antecedent_name ? consequent_name : data["antecedent_name"]
      moved_consequent = data["consequent_name"] == antecedent_name ? consequent_name : data["consequent_name"]

      if rel.nil?
        # Only recreate rows process! itself destroyed, which happens exactly
        # when the move would have made them self-referential; a row that is
        # gone for any other reason was deleted deliberately since.
        if moved_antecedent == moved_consequent
          recreate_relationship_undo(data)
        else
          Rails.logger.info("[TAU] Skipping #{data['class']} ##{data['id']}: deleted since the alias was processed.")
        end
      elsif rel.antecedent_name == moved_antecedent && rel.consequent_name == moved_consequent
        move_relationship_back_undo(rel, data)
      else
        Rails.logger.info("[TAU] Skipping #{data['class']} ##{data['id']}: modified since the alias was processed.")
      end
    end
  end

  # Destroyed during process! for becoming self-referential; recreate it.
  def recreate_relationship_undo(data)
    rel = data["class"].constantize.new(
      antecedent_name: data["antecedent_name"],
      consequent_name: data["consequent_name"],
      status: data["status"],
      approver_id: data["approver_id"],
      forum_topic_id: data["forum_topic_id"],
      forum_post_id: data["forum_post_id"],
      reason: data["reason"],
    )
    unless rel.save
      rel.status = "error: could not be restored by tag alias ##{id} undo: #{rel.errors.full_messages.join('; ')}"
      rel.save(validate: false)
    end
    return unless rel.persisted?
    # initialize_creator stamped the undoer and their IP; restore the original.
    rel.update_columns({ creator_id: data["creator_id"], creator_ip_addr: data["creator_ip_addr"] }.compact)
  end

  def move_relationship_back_undo(rel, data)
    rel.antecedent_name = data["antecedent_name"]
    rel.consequent_name = data["consequent_name"]
    return if rel.save

    rel.update_columns(
      antecedent_name: data["antecedent_name"],
      consequent_name: data["consequent_name"],
      status: "error: restored by tag alias ##{id} undo, but failed validation: #{rel.errors.full_messages.join('; ')}",
    )
  end

  def restore_category_undo(category_change)
    return if category_change.nil?
    tag = Tag.find_by(name: category_change["tag_name"])
    return if tag.nil? || tag.category != category_change["new_category"]
    unless tag.update(category: category_change["old_category"])
      Rails.logger.info("[TAU] Could not restore the category of #{tag.name}: #{tag.errors.full_messages.join('; ')}")
    end
  end

  def restore_artist_undo(artist_change)
    return if artist_change.nil?

    case artist_change["action"]
    when "rename"
      artist = Artist.find_by(id: artist_change["artist_id"])
      return if artist.nil? || artist.name != artist_change["new_name"]
      return if Artist.exists?(name: artist_change["old_name"])
      unless artist.update(name: artist_change["old_name"])
        Rails.logger.info("[TAU] Could not restore the name of artist ##{artist.id}: #{artist.errors.full_messages.join('; ')}")
      end
    when "transfer_linked_user"
      antecedent_artist = Artist.find_by(id: artist_change["antecedent_artist_id"])
      consequent_artist = Artist.find_by(id: artist_change["consequent_artist_id"])
      return if antecedent_artist.nil? || consequent_artist.nil?
      return if consequent_artist.linked_user_id != artist_change["linked_user_id"]
      return if antecedent_artist.linked_user_id.present?
      begin
        ActiveRecord::Base.transaction do
          consequent_artist.update!(linked_user_id: nil)
          antecedent_artist.update!(linked_user_id: artist_change["linked_user_id"])
        end
      rescue ActiveRecord::RecordInvalid => e
        Rails.logger.info("[TAU] Could not restore the linked user of artist ##{antecedent_artist.id}: #{e.message}")
      end
    end
  end

  def process!(update_topic: true)
    tries = 0

    begin
      CurrentUser.scoped(approver) do
        update!(status: "processing")
        create_undo_information
        move_aliases_and_implications
        ensure_category_consistency
        force_antecedent_invalid_category
        update_posts_locked_tags
        update_blacklists
        move_tag_subscriptions
        update_posts
        rename_artist
        forum_updater.update(approval_message(approver), "APPROVED") if update_topic
        update(status: "active", post_count: consequent_tag&.post_count || 0)
        TagAliasFinalizeJob.perform_async(id)
      end
    rescue Exception => e
      Rails.logger.error("[TA] #{e.message}\n#{e.backtrace}")
      if tries < 5 && !Rails.env.test?
        tries += 1
        sleep 2 ** tries
        retry
      end

      CurrentUser.scoped(approver) do
        forum_updater.update(failure_message(e), "FAILED") if update_topic
        update_columns(status: "error: #{e}")
      end
      TagAliasFinalizeJob.perform_async(id)
    end
  end

  def absence_of_transitive_relation
    # We don't want a -> b && b -> c chains if the b -> c alias was created first.
    # If the a -> b alias was created first, the new one will be allowed and the old one will be moved automatically instead.
    if TagAlias.active.exists?(antecedent_name: consequent_name)
      errors.add(:base, "A tag alias for #{consequent_name} already exists")
    end
  end

  # Aliasing away a tag-locked site's required tag would empty that site (doc 38 §10).
  def antecedent_is_not_site_required
    sites = CurrentSite.profiles_requiring(antecedent_name)
    return if sites.empty?
    errors.add(:antecedent_name, "'#{antecedent_name}' is a required tag of #{sites.map(&:id).join(', ')} and cannot be aliased away")
  end

  def move_aliases_and_implications
    aliases = TagAlias.where(["consequent_name = ?", antecedent_name])
    aliases.each do |ta|
      ta.consequent_name = consequent_name
      success = ta.save
      if !success && ta.errors.full_messages.join("; ") =~ /Cannot alias or implicate a tag to itself/
        ta.destroy
      end
      # Now aliased to invalid_tag too, so it gets the same treatment as our antecedent.
      force_invalid_category(ta.antecedent_tag) if success && ta.is_active? && consequent_is_invalid_tag?
    end

    implications = TagImplication.where(["antecedent_name = ?", antecedent_name])
    implications.each do |ti|
      ti.antecedent_name = consequent_name
      success = ti.save
      if !success && ti.errors.full_messages.join("; ") =~ /Cannot alias or implicate a tag to itself/
        ti.destroy
      end
    end

    implications = TagImplication.where(["consequent_name = ?", antecedent_name])
    implications.each do |ti|
      ti.consequent_name = consequent_name
      success = ti.save
      if !success && ti.errors.full_messages.join("; ") =~ /Cannot alias or implicate a tag to itself/
        ti.destroy
      end
    end
  end

  def should_change_consequent_category?
    return false if consequent_tag.post_count > 10_000 # Don't change category of large established tags.
    return false if consequent_tag.is_locked? # Prevent accidentally changing tag type if category locked.
    return false if consequent_tag.category != Tag.categories.general # Don't change the already existing category of the target tag
    return false if antecedent_tag.category == Tag.categories.general # Don't set the target tag to general
    true
  end

  def ensure_category_consistency
    return unless should_change_consequent_category?

    consequent_tag.update_attribute(:category, antecedent_tag.category)
  end

  def consequent_is_invalid_tag?
    consequent_name == Danbooru.config.invalid_tag_name
  end

  def force_invalid_category(tag)
    return if tag.category == Tag.categories.invalid

    tag.update!(category: Tag.categories.invalid)
  end

  def force_antecedent_invalid_category
    return unless consequent_is_invalid_tag?

    force_invalid_category(antecedent_tag)
  end

  # The antecedent plus the antecedents of active aliases that move_aliases_and_implications re-points at invalid_tag.
  def invalid_category_changes_snapshot
    return [] unless consequent_is_invalid_tag?

    names = [antecedent_name] + TagAlias.active.where(consequent_name: antecedent_name).pluck(:antecedent_name)
    Tag.where(name: names).where.not(category: Tag.categories.invalid).map do |tag|
      { "tag_name" => tag.name, "old_category" => tag.category, "new_category" => Tag.categories.invalid }
    end
  end

  def update_blacklists
    User.without_timeout do
      User.where_ilike(:blacklisted_tags, "*#{antecedent_name}*").find_each(batch_size: 50) do |user|
        fixed_blacklist = TagAlias.to_aliased_query(user.blacklisted_tags, comments: true)
        user.update_column(:blacklisted_tags, fixed_blacklist)
      end
    end
  end

  # Not reversed by undo: subscribers stay on the consequent.
  def move_tag_subscriptions
    antecedent_id = Tag.where(name: antecedent_name).pick(:id)
    return if antecedent_id.nil? || !TagSubscription.exists?(tag_id: antecedent_id)
    consequent_id = Tag.find_or_create_by_name(consequent_name).id
    TagSubscription.where(tag_id: antecedent_id)
                   .where.not(user_id: TagSubscription.where(tag_id: consequent_id).select(:user_id))
                   .update_all(tag_id: consequent_id)
    TagSubscription.where(tag_id: antecedent_id).delete_all
  end

  def update_posts_locked_tags
    Post.without_timeout do
      Post.where_ilike(:locked_tags, "*#{antecedent_name}*").find_each(batch_size: 50) do |post|
        fixed_tags = TagAlias.to_aliased_query(post.locked_tags)
        post.update_column(:locked_tags, fixed_tags)
      end
    end
  end

  def create_undo_information
    # process! retries from the top on failure, so this can run more than once.
    # A completed snapshot (the side effects record is created last) must be
    # kept, not rebuilt: it describes the pre-alias state, which the failed
    # attempt's mutations may have already partially destroyed. An incomplete
    # snapshot means no mutations have happened yet, so rebuilding is safe.
    unapplied = tag_rel_undos.where(applied: false)
    return if unapplied.any?(&:side_effects?)
    unapplied.destroy_all

    Post.without_timeout do
      implied = implied_tag_closure
      added = {}
      Post.sql_raw_tag_match(antecedent_name).find_each do |post|
        # The set the post-save pipeline is about to add: the consequent plus
        # its implication chain. A post that already carries the consequent
        # gains nothing — its implications were enforced on an earlier save.
        added[post.id.to_s] = if post.tag_array.include?(consequent_name)
                                []
                              else
                                ([consequent_name] + implied) - post.tag_array
                              end

        if added.size >= POST_LIMIT
          create_undo_posts_chunk(added)
          added = {}
        end
      end
      create_undo_posts_chunk(added) if added.any?
      tag_rel_undos.create!(undo_data: undo_side_effects_snapshot)
    end
  end

  # Every tag the active implication chain hangs off the consequent, i.e. what
  # update_posts will auto-add alongside it. Also seeded with the antecedent:
  # move_aliases_and_implications is about to rewrite its implications onto
  # the consequent, so they will be live by the time the posts are saved.
  # Neither seed appears in the result.
  def implied_tag_closure
    seen = Set[antecedent_name, consequent_name]
    result = []
    children = seen.to_a

    until children.empty?
      children = TagImplication.active.where(antecedent_name: children).distinct.pluck(:consequent_name) - seen.to_a
      seen.merge(children)
      result.concat(children)
    end

    result
  end

  def create_undo_posts_chunk(added)
    tag_rel_undos.create!(undo_data: {
      "version" => 3,
      "kind" => "posts",
      "added" => added,
    })
  end

  # Records everything process! is about to change besides post tags, so that
  # process_undo! can put it back. Must be captured before the mutating steps run.
  def undo_side_effects_snapshot
    relationships =
      TagAlias.where(consequent_name: antecedent_name).map { |ta| serialize_relationship(ta) } +
      TagImplication.where(antecedent_name: antecedent_name).map { |ti| serialize_relationship(ti) } +
      TagImplication.where(consequent_name: antecedent_name).map { |ti| serialize_relationship(ti) }

    category_change = if should_change_consequent_category?
                        {
                          "tag_name" => consequent_name,
                          "old_category" => consequent_tag.category,
                          "new_category" => antecedent_tag.category,
                        }
                      end

    {
      "version" => 2,
      "kind" => "side_effects",
      "alias" => { "antecedent_name" => antecedent_name, "consequent_name" => consequent_name },
      "relationships" => relationships,
      "category_change" => category_change,
      "antecedent_category_changes" => invalid_category_changes_snapshot,
      "artist_change" => artist_change_snapshot,
    }
  end

  def serialize_relationship(rel)
    {
      "class" => rel.class.name,
      "id" => rel.id,
      "antecedent_name" => rel.antecedent_name,
      "consequent_name" => rel.consequent_name,
      "status" => rel.status,
      "creator_id" => rel.creator_id,
      "creator_ip_addr" => rel.creator_ip_addr.to_s,
      "approver_id" => rel.approver_id,
      "forum_topic_id" => rel.forum_topic_id,
      "forum_post_id" => rel.forum_post_id,
      "reason" => rel.reason,
    }
  end

  def artist_change_snapshot
    case artist_rename_action
    when :rename
      {
        "action" => "rename",
        "artist_id" => antecedent_tag.artist.id,
        "old_name" => antecedent_tag.artist.name,
        "new_name" => consequent_name,
      }
    when :transfer_linked_user
      {
        "action" => "transfer_linked_user",
        "antecedent_artist_id" => antecedent_tag.artist.id,
        "consequent_artist_id" => consequent_tag.artist.id,
        "linked_user_id" => antecedent_tag.artist.linked_user_id,
      }
    end
  end

  def artist_rename_action
    return unless antecedent_tag.category == Tag.categories.artist && antecedent_tag.artist.present?
    if consequent_tag.artist.blank?
      :rename
    elsif antecedent_tag.artist.linked_user_id.present? && consequent_tag.artist.linked_user_id.blank?
      :transfer_linked_user
    end
  end

  def rename_artist
    case artist_rename_action
    when :rename
      antecedent_tag.artist.update!(name: consequent_name)
    when :transfer_linked_user
      ActiveRecord::Base.transaction do
        consequent_tag.artist.update!(linked_user_id: antecedent_tag.artist.linked_user_id)
        antecedent_tag.artist.update!(linked_user_id: nil)
      end
    end
  end

  def reject!(update_topic: true)
    update(status: "deleted")
    forum_updater.update(reject_message(CurrentUser.user), "REJECTED") if update_topic
  end

  def self.update_cached_post_counts_for_all
    TagAlias.without_timeout do
      connection.execute("UPDATE tag_aliases SET post_count = tags.post_count FROM tags WHERE tags.name = tag_aliases.consequent_name")
    end
  end

  def mod_action_description
    %Q("tag alias ##{id}":[#{Rails.application.routes.url_helpers.tag_alias_path(self)}]: [[#{antecedent_name}]] -> [[#{consequent_name}]])
  end

  def create_mod_action
    alias_desc = mod_action_description

    if previously_new_record?
      ModAction.log(:tag_alias_create, {alias_id: id, alias_desc: alias_desc})
    else
      # format the changes hash more nicely.
      change_desc = saved_changes.except(:updated_at).map do |attribute, values|
        old, new = values[0], values[1]
        if old.nil?
          %Q(set #{attribute} to "#{new}")
        else
          %Q(changed #{attribute} from "#{old}" to "#{new}")
        end
      end.join(", ")

      ModAction.log(:tag_alias_update, {alias_id: id, alias_desc: alias_desc, change_desc: change_desc})
    end
  end

  def dtext_label
    "[ta:#{id}]"
  end
end
