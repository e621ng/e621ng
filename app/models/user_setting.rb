# frozen_string_literal: true

# Durable per-account copy of a subset of the user's localStorage-backed
# preferences. One row per user; `users.settings_revision` is bumped on every
# change so a normal page load can detect staleness without querying this table.
class UserSetting < ApplicationRecord
  belongs_to :user

  # Keys the client may persist, and the primitive JSON type each accepts.
  # The actual option sets (theme names, logos, fonts, etc.) are a frontend
  # concern, not validated here -- these are presentation preferences, not
  # authorization or security state.
  ALLOWED_SETTINGS = {
    "theme_main" => :string,
    "theme_extra" => :string,
    "theme_palette" => :string,
    "theme_font" => :string,
    "theme_navbar" => :string,
    "theme_gestures" => :boolean,
    "theme_sticky_header" => :boolean,
    "theme_logo" => :string,
    "posts_wiki_excerpt" => :integer,
    "posts_sticky_search" => :boolean,
    "posts_autocomplete_cache" => :boolean,
    "posts_video_player" => :string,
    "posts_video_auto_play" => :boolean,
    "site_events" => :boolean,
    "site_time_switch" => :boolean,
  }.freeze

  # Generous for any real option name; the option lists themselves stay in the frontend.
  MAX_STRING_BYTES = 256

  def self.valid_value?(key, value)
    case ALLOWED_SETTINGS[key.to_s]
    when :boolean then [true, false].include?(value)
    when :string then value.is_a?(String) && value.bytesize <= MAX_STRING_BYTES
    when :integer then value.is_a?(Integer)
    else false
    end
  end

  # Merges `changes` and bumps the revision atomically under the user row lock,
  # the same lock UserDeletion takes, so a request that authenticated before a
  # deletion can't recreate the row after it. The increment skips validations
  # and callbacks, which legacy accounts might not pass.
  def self.apply_changes!(user, changes)
    user.with_lock do
      raise User::PrivilegeError, "Account deleted" if UserDeletion.deleted?(user)

      record = find_or_initialize_by(user: user)
      record.update!(settings: record.settings.merge(changes))
      user.increment!(:settings_revision)
      [user.settings_revision, record.settings]
    end
  end
end
