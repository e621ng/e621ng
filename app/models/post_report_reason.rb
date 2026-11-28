# frozen_string_literal: true

class PostReportReason < ApplicationRecord
  belongs_to_creator
  validates :reason, uniqueness: { case_sensitive: false }

  after_destroy -> { self.class.invalidate_cache }
  after_save -> { self.class.invalidate_cache }

  def self.for_radio
    Rails.cache.fetch("post_report_reasons:for_radio") do
      order("id DESC").to_a
    end
  end

  def self.invalidate_cache
    Rails.cache.delete("post_report_reasons:for_radio")
  end
end
