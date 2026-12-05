# frozen_string_literal: true

module UsersHelper
  # Device sections are stored in the browser, and are the only ones shown to logged-out users.
  SettingsSection = Struct.new(:key, :label, :device) do
    def device? = device == true
  end

  # Order matters: the first visible section is the default. Each key renders users/partials/edit/_<key>.
  SETTINGS_SECTIONS = [
    SettingsSection.new("account", "Account"),
    SettingsSection.new("profile", "Profile"),
    SettingsSection.new("posts", "Posts"),
    SettingsSection.new("filtering", "Filtering"),
    SettingsSection.new("messages", "Messages"),
    SettingsSection.new("interface", "Interface"),
    SettingsSection.new("appearance", "Appearance", true),
    SettingsSection.new("device", "Device", true),
    SettingsSection.new("shortcuts", "Keyboard Shortcuts", true),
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
    return SETTINGS_SECTIONS if CurrentUser.user.is_logged_in?
    SETTINGS_SECTIONS.select(&:device?)
  end

  def active_settings_section(key)
    key = LEGACY_SETTINGS_SECTIONS.fetch(key, key)
    settings_sections.find { |section| section.key == key } || settings_sections.first
  end

  # Saves one long-form settings entry. Without JavaScript, it submits the whole settings form instead.
  def settings_save_button
    tag.settings_save do
      tag.button("Save", type: "submit", class: "st-button settings-save", data: { settings_save: true })
    end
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
