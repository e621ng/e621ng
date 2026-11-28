# frozen_string_literal: true

class PostTranslation < ApplicationRecord
  LANGUAGES = {
    "DE" => "German", "EN" => "English", "ES" => "Spanish", "FR" => "French",
    "JA" => "Japanese", "PT" => "Portuguese", "RU" => "Russian", "ZH" => "Chinese",
  }.freeze

  belongs_to :post
  belongs_to :staff_file
  belongs_to :creator, class_name: "User"

  before_validation { self.language = language.to_s.upcase }

  validates :language, inclusion: { in: LANGUAGES.keys }, uniqueness: { scope: :post_id }
  validates :permission_reference, presence: true, if: :published?
  validate :image_posts_only

  scope :published, -> { where.not(published_at: nil) }

  def published?
    published_at.present?
  end

  def language_name
    LANGUAGES.fetch(language)
  end

  private

  def image_posts_only
    errors.add(:post, "must be an image") if post && !post.is_image?
    errors.add(:staff_file, "must be an image") if staff_file && !staff_file.is_image?
  end
end
