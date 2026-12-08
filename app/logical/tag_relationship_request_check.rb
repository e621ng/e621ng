# frozen_string_literal: true

# Dry-run of a tag alias / implication request for the live feedback on the request forms.
# Runs the real model validations without writing anything, then adds advisory warnings
# and a list of related requests.
class TagRelationshipRequestCheck
  RELATED_LIMIT = 10
  # Consequent this many times smaller than the antecedent looks reversed.
  # Implications get the same margin: an under-tagged general tag is a common reason to request one.
  REVERSED_RATIO = 10
  REVERSED_MIN_POSTS = 10
  DUPLICATE_STATUSES = %w[active processing queued pending].freeze

  attr_reader :relationship_class, :antecedent_name, :consequent_name

  def initialize(relationship_class, antecedent_name, consequent_name)
    @relationship_class = relationship_class
    @antecedent_name = Tag.normalize_name(antecedent_name)
    @consequent_name = Tag.normalize_name(consequent_name)
    @warnings = []
    @related = []
  end

  def as_json(*)
    {
      antecedent_name: antecedent_name,
      consequent_name: consequent_name,
      antecedent: tag_info(antecedent_tag),
      consequent: tag_info(consequent_tag),
      errors: validation_errors,
      warnings: names_present? ? warnings : [],
      related: names_present? ? related : [],
    }
  end

  def names_present?
    antecedent_name.present? && consequent_name.present?
  end

  def alias?
    relationship_class == TagAlias
  end

  def kind
    alias? ? "alias" : "implication"
  end

  def antecedent_tag
    @antecedent_tag ||= Tag.find_by(name: antecedent_name) || Tag.new(name: antecedent_name, post_count: 0)
  end

  def consequent_tag
    @consequent_tag ||= Tag.find_by(name: consequent_name) || Tag.new(name: consequent_name, post_count: 0)
  end

  def validation_errors
    return @validation_errors if defined?(@validation_errors)

    rel = relationship_class.new(antecedent_name: antecedent_name, consequent_name: consequent_name, status: "pending")
    # Pre-set so the association defaults don't find_or_create (and apply category prefixes)
    rel.antecedent_tag = antecedent_tag
    rel.consequent_tag = consequent_tag
    rel.valid?
    return @validation_errors = ["Pick two different tags"] if names_present? && antecedent_name == consequent_name

    # The generic "has already been taken" is replaced by a message naming the existing request
    rel.errors.delete(:antecedent_name, :taken)
    @validation_errors = rel.errors.map { |error| error_message(error) } + duplicate_errors
  end

  def warnings
    return @warnings if @warnings_built

    @warnings_built = true
    return @warnings if antecedent_name == consequent_name

    alias? ? alias_warnings : implication_warnings
    reversed_warning
    @warnings
  end

  def related
    return @related if @related_built

    @related_built = true
    validation_errors # adds the blocking duplicates first
    add_related(relationship_class.duplicate_relevant.where(antecedent_name: consequent_name, consequent_name: antecedent_name), "Request in the opposite direction")
    add_related(other_class.duplicate_relevant.where(antecedent_name: antecedent_name, consequent_name: consequent_name), "Same tags as an #{other_kind}")
    add_related(relationship_class.where(antecedent_name: antecedent_name, consequent_name: consequent_name).where.not(status: DUPLICATE_STATUSES), "Previously requested")
    add_related_burs
    @related.uniq! { |r| [r[:type], r[:id]] }
    @related.first(RELATED_LIMIT)
  end

  private

  def other_class
    alias? ? TagImplication : TagAlias
  end

  def other_kind
    alias? ? "implication" : "alias"
  end

  def duplicate_errors
    scope = relationship_class.duplicate_relevant.where(antecedent_name: antecedent_name)
    scope = scope.where(consequent_name: consequent_name) unless alias?

    scope.order(id: :desc).limit(RELATED_LIMIT).map do |rel|
      add_related([rel], "Blocks this request")
      if rel.consequent_name == consequent_name
        "This #{kind} has already been requested (##{rel.id}, #{rel.status})"
      else
        "#{antecedent_name} is already aliased to #{rel.consequent_name} (##{rel.id}, #{rel.status})"
      end
    end
  end

  def alias_warnings
    if antecedent_tag.post_count == 0
      warn("#{antecedent_name} has no posts. The alias will only catch future uses of it, such as a common misspelling.")
    end

    if consequent_tag.post_count == 0
      warn("#{consequent_name} has no posts. That is fine if you are renaming #{antecedent_name}; otherwise check the spelling.")
    end

    consequent_alias = active_alias_for(consequent_name)
    if consequent_alias && consequent_alias.consequent_name != antecedent_name
      warn("#{consequent_name} is itself aliased to #{consequent_alias.consequent_name}.",
           action("Use #{consequent_alias.consequent_name} instead", antecedent_name, consequent_alias.consequent_name))
    end

    if antecedent_tag.persisted? && consequent_tag.persisted? && antecedent_tag.category != consequent_tag.category
      warn("#{antecedent_name} is in the #{antecedent_tag.category_name} category, but #{consequent_name} is in the #{consequent_tag.category_name} category. Make sure the alias target has the right category.")
    end
  end

  def implication_warnings
    if antecedent_tag.post_count == 0
      warn("#{antecedent_name} has no posts, so this implication will not change any posts right now.")
    end

    if consequent_tag.post_count == 0
      warn("#{consequent_name} has no posts. Check the spelling.")
    end

    { antecedent_name => :antecedent, consequent_name => :consequent }.each do |name, side|
      target = active_alias_for(name)&.consequent_name
      next if target.nil? || target.in?([antecedent_name, consequent_name])

      warn("#{name} is aliased to #{target}.",
           side == :antecedent ? action("Use #{target} instead", target, consequent_name) : action("Use #{target} instead", antecedent_name, target))
    end
  end

  def reversed_warning
    ant = antecedent_tag.post_count
    con = consequent_tag.post_count
    return if ant < REVERSED_MIN_POSTS || con == 0

    return unless con * REVERSED_RATIO < ant

    message = if alias?
                "#{antecedent_name} has #{ant.to_fs(:delimited)} posts, but #{consequent_name} only has #{con.to_fs(:delimited)}. An alias moves posts from the first tag to the second. Did you mean the other way around?"
              else
                "#{consequent_name} has far fewer posts than #{antecedent_name} (#{con.to_fs(:delimited)} vs #{ant.to_fs(:delimited)}). Implications go from the more specific tag to the more general one. If #{consequent_name} is the more general tag and just under-tagged, this is fine. Otherwise, did you mean the other way around?"
              end
    warn(message, action("Swap the tags", consequent_name, antecedent_name))
  end

  def active_alias_for(name)
    @active_aliases ||= TagAlias.active.where(antecedent_name: [antecedent_name, consequent_name]).index_by(&:antecedent_name)
    @active_aliases[name]
  end

  def add_related_burs
    pattern = "%#{ApplicationRecord.sanitize_sql_like(antecedent_name)}%"
    BulkUpdateRequest.pending.where("script ILIKE ?", pattern).order(id: :desc).limit(50).each do |bur|
      tokens = BulkUpdateRequestImporter.tokenize(bur.script)
      next unless tokens.any? { |t| t[0].in?(%i[create_alias create_implication]) && [t[1], t[2]].map { |n| Tag.normalize_name(n) }.sort == [antecedent_name, consequent_name].sort }

      @related << { type: "bulk_update_request", id: bur.id, status: bur.status, label: "Bulk update request ##{bur.id}", url: routes.bulk_update_request_path(bur), note: "Pending BUR involving both tags" }
    rescue BulkUpdateRequestImporter::Error
      next
    end
  end

  def add_related(relationships, note)
    relationships = relationships.limit(RELATED_LIMIT) if relationships.respond_to?(:limit)
    relationships.each do |rel|
      type = rel.is_a?(TagAlias) ? "alias" : "implication"
      @related << {
        type: type,
        id: rel.id,
        status: rel.status,
        label: "#{type.capitalize} ##{rel.id}: #{rel.antecedent_name} → #{rel.consequent_name}",
        url: routes.polymorphic_path(rel),
        note: note,
      }
    end
  end

  def friendly_base_messages
    {
      "Tag implication can not create a circular relation with another tag implication" => "#{consequent_name} already implies #{antecedent_name}, so this would create a loop",
      "Antecedent tag must not be aliased to another tag" => "#{antecedent_name} is aliased to another tag and cannot be implicated",
      "Consequent tag must not be aliased to another tag" => "#{consequent_name} is aliased to another tag and cannot be implicated",
      "A tag alias for #{consequent_name} already exists" => existing_consequent_alias_message,
    }
  end

  def existing_consequent_alias_message
    target = active_alias_for(consequent_name)&.consequent_name
    if target == antecedent_name
      "#{consequent_name} is already aliased to #{antecedent_name}, so this alias would go the opposite way"
    elsif target
      "#{consequent_name} is itself aliased to #{target}, and aliases cannot be chained"
    else
      "#{consequent_name} is itself aliased to another tag, and aliases cannot be chained"
    end
  end

  # Tag name errors already quote the name; the attribute prefix would only add jargon
  def error_message(error)
    return friendly_base_messages.fetch(error.message, error.message) if error.attribute == :base
    return "You #{error.message}" if error.attribute == :creator
    return error.message if error.attribute.in?(%i[antecedent_name consequent_name]) && error.message.start_with?("'")
    error.full_message
  end

  def routes
    Rails.application.routes.url_helpers
  end

  def tag_info(tag)
    return nil if tag.name.blank?

    {
      name: tag.name,
      exists: tag.persisted?,
      post_count: tag.post_count,
      category: tag.persisted? ? tag.category : nil,
      category_name: tag.persisted? ? tag.category_name : nil,
    }
  end

  def warn(message, action = nil)
    @warnings << { message: message, action: action }.compact
  end

  def action(label, antecedent, consequent)
    { label: label, antecedent_name: antecedent, consequent_name: consequent }
  end
end
