# frozen_string_literal: true

# A single topic in the /forums listings (doc 46).
# pinned: renders a sticky topic with a striped background.
class ForumTopicRowComponent < ViewComponent::Base
  include IconHelper

  with_collection_parameter :topic

  def initialize(topic:, pinned: false)
    super()
    @topic = topic
    @pinned = pinned
  end

  private

  attr_reader :topic, :pinned

  def unread?
    return @unread if defined?(@unread)
    @unread = CurrentUser.is_logged_in? && !topic.read_by?(CurrentUser.user)
  end

  def reply_count
    [topic.visible_post_count - 1, 0].max
  end

  def updater_name
    topic.updater&.pretty_name.presence || "anonymous"
  end

  # Same level colouring as link_to_user, without the profile link
  def updater_classes
    classes = ["forum-topic-item-updater"]
    classes.push("user-level-name", topic.updater.level_css_class) if topic.updater
    classes.join(" ")
  end

  def row_classes
    classes = ["forum-topic-item"]
    classes << "pinned" if pinned
    classes << "unread" if unread?
    classes.join(" ")
  end
end
