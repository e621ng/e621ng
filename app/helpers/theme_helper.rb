# frozen_string_literal: true

module ThemeHelper
  # Shared with LStorage; changes in development need a server restart.
  EARLY_SETTINGS_JSON = JSON.parse(File.read(Danbooru::EnvironmentConfiguration::EARLY_SETTINGS_PATH)).freeze
  EARLY_SETTINGS = EARLY_SETTINGS_JSON.values.flat_map(&:values)
                                      .map { |entry| entry.except("options").freeze }.freeze

  # Static manifest with the current site's `theme_defaults` applied.
  def early_settings_manifest
    defaults = Danbooru.config.theme_defaults
    return EARLY_SETTINGS if defaults.blank?

    overrides = defaults.to_h do |name, value|
      [EARLY_SETTINGS_JSON.dig(*Danbooru::EnvironmentConfiguration::THEME_DEFAULT_ENTRIES.fetch(name), "key"), value]
    end
    EARLY_SETTINGS.map do |entry|
      overrides.key?(entry["key"]) ? entry.merge("default" => overrides[entry["key"]]) : entry
    end
  end
end
