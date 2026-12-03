# frozen_string_literal: true

module BulkUpdateRequestsHelper
  # Sortable columns of the bulk update request index, see IndexSortHelper.
  # Status sorts the pending requests first, newest first within each status, and has no reverse.
  BUR_INDEX_SORTS = {
    id: { "id_desc" => "descending", "id_asc" => "ascending" },
    status: { "status_desc" => "ascending" },
    updated_at: { "updated_at_desc" => "descending", "updated_at_asc" => "ascending" },
  }.freeze

  # The index defaults to the pending requests first, as does any order the model does not know.
  # No column sorts by the vote score.
  def bur_sort_link(column, label, classes)
    current = current_index_order(BUR_INDEX_SORTS, default: "status_desc", aliases: { "score_desc" => nil, "score_asc" => nil })
    index_sort_link(BUR_INDEX_SORTS, column, label, classes, current: current)
  end

  # The links of a request in the listing: Show, then whichever of Approve, Reject and Edit the user may use.
  def bur_listing_links(bur)
    links = [link_to("Show", bulk_update_request_path(bur))]
    links << link_to("Approve", approve_bulk_update_request_path(bur), method: :post, data: { confirm: "Are you sure you want to approve this bulk update request?" }) if bur.approvable?(CurrentUser.user)
    links << link_to("Reject", bur, method: :delete, data: { confirm: "Are you sure you want to reject this bulk update request?" }) if bur.rejectable?(CurrentUser.user)
    links << link_to("Edit", edit_bulk_update_request_path(bur), data: { hotkey: "edit" }) if bur.editable?(CurrentUser.user)
    safe_join(links, " | ")
  end

  # The script of a request in the listing, one line per command. Like the alias and implication list, each tag
  # is coloured by its category and followed by its muted post count. Admins see the commands already carried out
  # struck through in green and the failed ones in red, as on the request's page. The parsed commands are cached
  # like the DText script the page shows.
  def bur_listing_script(bur)
    cache_key = "bur-listing-script#{CurrentUser.is_admin? ? '-mod' : ''}#{bur.cache_key_with_version}"
    commands = Cache.fetch(cache_key, expires_in: 1.hour) do
      tokens = BulkUpdateRequestImporter.tokenize(bur.script)
      script_tags = collect_script_tags(tokens)
      tokens.map do |cmd, arg1, arg2, comment|
        state = "done" if approved?(cmd, arg1, arg2)
        state ||= "failed" if failed?(cmd, arg1, arg2)
        tags = [arg1, arg2].map { |name| [name, script_tags[name]&.category, script_tags[name]&.post_count.to_i] }
        [cmd.to_s, tags, comment, state]
      end
    rescue BulkUpdateRequestImporter::Error
      nil
    end
    return tag.span("Invalid script", class: "text-error") if commands.nil?

    safe_join(commands.map { |command| bur_listing_command(bur, *command) })
  end

  # One command of bur_listing_script, in three cells: what it does, the tag it acts on, and the target if any.
  # The arrow before the target comes from the stylesheet, which lines the cells up in columns on wide screens.
  def bur_listing_command(bur, cmd, tags, comment, state)
    (from, from_category, from_count), (to, to_category, to_count) = tags
    # A mass update's sides are tag searches, and a category change's target is a category.
    from_side = cmd == "mass_update" ? link_to_wiki_or_new(from) : bur_listing_tag(from, from_category, from_count)
    to_side = case cmd
              when "nuke_tag" then nil
              when "change_category" then to
              when "mass_update" then link_to_wiki_or_new(to)
              else bur_listing_tag(to, to_category, to_count)
              end
    note = comment if bur.is_pending? && comment.present?
    cells = [tag.span(cmd.tr("_", " "), class: "bl-cmd-action"), " ", tag.span(safe_join([from_side, (note unless to_side)].compact), class: "bl-cmd-from")]
    cells += [" ", tag.span(safe_join([to_side, note].compact), class: "bl-cmd-to")] if to_side
    tag.div(safe_join(cells), class: ["bl-command", ("bl-command-#{state}" if state)])
  end

  def bur_listing_tag(name, category, count)
    safe_join([tag.span(link_to_wiki_or_new(name), class: ("category-#{category}" if category)), " ", tag.span(count, class: "count")])
  end

  def approved?(command, antecedent, consequent)
    return false unless CurrentUser.is_admin?

    case command
    when :create_alias
      TagAlias.where(antecedent_name: antecedent, consequent_name: consequent, status: %w(active processing queued)).exists?

    when :create_implication
      TagImplication.where(antecedent_name: antecedent, consequent_name: consequent, status: %w(active processing queued)).exists?

    when :remove_alias
      TagAlias.where(antecedent_name: antecedent, consequent_name: consequent, status: "deleted").exists? || !TagAlias.where(antecedent_name: antecedent, consequent_name: consequent).exists?

    when :remove_implication
      TagImplication.where(antecedent_name: antecedent, consequent_name: consequent, status: "deleted").exists? || !TagImplication.where(antecedent_name: antecedent, consequent_name: consequent).exists?

    when :change_category
      tag, category = antecedent, consequent
      Tag.where(name: tag, category: Tag.categories.value_for(category)).exists?

    else
      false
    end
  end

  def failed?(command, antecedent, consequent)
    return false unless CurrentUser.is_admin?

    case command
    when :create_alias
      TagAlias.where(antecedent_name: antecedent, consequent_name: consequent).where("status like ?", "error: %").exists?

    when :create_implication
      TagImplication.where(antecedent_name: antecedent, consequent_name: consequent).where("status like ?", "error: %").exists?

    else
      false
    end
  end

  def collect_script_tags(tokenized)
    names = ::Set.new()
    tokenized.each do |cmd, arg1, arg2|
      case cmd
      when :create_alias, :create_implication, :remove_alias, :remove_implication
        names.add(arg1)
        names.add(arg2)
      when :change_category, :nuke_tag
        names.add(arg1)
      end
    end
    Tag.find_by_name_list(names)
  end

  def script_tag_links(cmd, arg1, arg2, script_tags)
    arg1_count = script_tags[arg1].try(:post_count).to_i
    arg2_count = script_tags[arg2].try(:post_count).to_i

    case cmd
    when :create_alias, :create_implication, :remove_alias, :remove_implication
      "[[#{arg1}]] (#{arg1_count}) -> [[#{arg2}]] (#{arg2_count})"

    when :mass_update
      "[[#{arg1}]] -> [[#{arg2}]]"

    when :nuke_tag
      "[[#{arg1}]] (#{arg1_count})"

    when :change_category
      "[[#{arg1}]] (#{arg1_count}) -> #{arg2}"
    end
  end

  def script_with_line_breaks(bur, with_decorations:)
    cache_key = "#{CurrentUser.is_admin? ? 'mod' : ''}#{with_decorations ? 'color' : ''}#{bur.cache_key_with_version}"
    Cache.fetch(cache_key, expires_in: 1.hour) do
      script_tokenized = BulkUpdateRequestImporter.tokenize(bur.script)
      script_tags = collect_script_tags(script_tokenized)
      script_tokenized.map do |cmd, arg1, arg2, arg3|
        if with_decorations && approved?(cmd, arg1, arg2)
          btag = "[color=green][s]"
          etag = "[/s][/color]"
        elsif with_decorations && failed?(cmd, arg1, arg2)
          btag = '[color=red][s]'
          etag = "[/s][/color]"
        end
        links = script_tag_links(cmd, arg1, arg2, script_tags)
        "#{btag}#{cmd.to_s.tr("_", " ")} #{links}#{arg3 if bur.is_pending?}#{etag}"
      end.join("\n")
    rescue BulkUpdateRequestImporter::Error
      "!!!!!!Invalid Script!!!!!!"
    end
  end
end
