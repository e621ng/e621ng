# frozen_string_literal: true

module UsersHelper
  SettingsSection = Struct.new(:key, :label)

  # Order matters: the first section is the default. Each key renders users/partials/edit/_<key>.
  SETTINGS_SECTIONS = [
    SettingsSection.new("account", "Account"),
    SettingsSection.new("profile", "Profile"),
    SettingsSection.new("posts", "Posts"),
    SettingsSection.new("filtering", "Filtering"),
    SettingsSection.new("messages", "Messages"),
    SettingsSection.new("interface", "Interface"),
    SettingsSection.new("developer", "Developer"),
  ].freeze

  # Keys from the previous layout, kept so that old links still land somewhere sensible.
  LEGACY_SETTINGS_SECTIONS = {
    "basic" => "account",
    "advanced" => "posts",
    "apps" => "account",
    "blacklist" => "filtering",
  }.freeze

  def settings_sections
    SETTINGS_SECTIONS
  end

  def active_settings_section(key)
    key = LEGACY_SETTINGS_SECTIONS.fetch(key, key)
    SETTINGS_SECTIONS.find { |section| section.key == key } || SETTINGS_SECTIONS.first
  end

  # Sortable columns of the user index, see IndexSortHelper. Only the join date sorts from the list: the other
  # orders read every user (or join their statuses) on a table of millions, so they stay in the search form.
  USER_INDEX_SORTS = {
    created_at: { "id_desc" => "descending", "id_asc" => "ascending" },
  }.freeze

  # The user index defaults to the newest users; no column sorts by the search form's other orders.
  def user_sort_link(column, label, classes)
    aliases = %w[name post_upload_count note_count post_update_count upload_karma].index_with { nil }
    current = current_index_order(USER_INDEX_SORTS, default: "id_desc", aliases: aliases)
    index_sort_link(USER_INDEX_SORTS, column, label, classes, current: current)
  end

  def email_sig(user, purpose, expires = nil)
    EmailLinkValidator.generate(user.id.to_s, purpose, expires)
  end

  def email_domain_search(email)
    return unless email.present? && email.include?("@")

    domain = email.split("@").last
    link_to "»", users_path(search: { email_matches: "*@#{domain}" })
  end

  def user_level_badge(user)
    return if user.nil?

    if CurrentUser.user.is_staff? && user.is_restricted? && user.recent_ban&.prevent_login?
      return tag.span(class: "level-badge user-blocked", title: "This user had been forcibly logged out.") do
        "EXPUNGED"
      end
    end

    tag.span(class: "level-badge #{user.level_css_class}") do
      user.level_string.upcase
    end
  end

  def user_custom_title_badge(user)
    return if user.nil?
    return if user.custom_title.blank?

    tag.span(class: "level-badge #{user.level_css_class}") do
      user.custom_title.upcase
    end
  end

  def user_level_plain(user)
    return if user.nil?

    user.custom_title.presence || user.level_string
  end

  def user_bd_staff_badge(user)
    return if user.nil?
    return unless user.is_bd_staff?

    tag.span(class: "level-badge") do
      "BD STAFF"
    end
  end
end
