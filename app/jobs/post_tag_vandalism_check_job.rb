# frozen_string_literal: true

class PostTagVandalismCheckJob < ApplicationJob
  sidekiq_options queue: "default"

  REASON_PREFIX = "AutoMod: Tag vandalism"

  def perform(version_id)
    version = PostVersion.find(version_id)
    updater = version.updater
    return if updater.nil? || updater.is_system? || updater.is_janitor?

    after = version.tag_array.size
    removed = version.removed_tags.size
    before = after - version.added_tags.size + removed
    return unless vandalism?(before, after, removed)

    # Row lock serializes concurrent jobs for the same user so only one ticket is opened.
    updater.with_lock do
      next if open_ticket_exists?(updater)

      CurrentUser.as_system do
        Ticket.create!(
          creator_id: User.system.id,
          creator_ip_addr: "127.0.0.1",
          disp_id: updater.id,
          status: "pending",
          qtype: "user",
          reason: reason(version, before, after, removed),
        )
      end
    end
  rescue ActiveRecord::RecordNotFound
    # Version or post removed before the job ran; nothing to do.
  end

  private

  def vandalism?(before, after, removed)
    min_tags = Danbooru.config.tag_vandalism_min_tags
    return false if removed == 0 || before < min_tags
    removed.fdiv(before) > Danbooru.config.tag_vandalism_removal_ratio || after < min_tags
  end

  def open_ticket_exists?(user)
    Ticket.active
          .where(qtype: "user", accused_id: user.id, creator_id: User.system.id)
          .where("reason LIKE ?", "#{REASON_PREFIX}%")
          .exists?
  end

  def reason(version, before, after, removed)
    percent = (removed * 100.0 / before).round
    <<~DTEXT.strip
      #{REASON_PREFIX}
      Edit to post ##{version.post_id} removed #{removed} of #{before} tags (#{percent}%), leaving #{after}.
      "Post history":/post_versions?search[post_id]=#{version.post_id} | "All edits by this user":/post_versions?search[updater_id]=#{version.updater_id}
    DTEXT
  end
end
