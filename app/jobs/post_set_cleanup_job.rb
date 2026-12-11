# frozen_string_literal: true

# Cleans up denormalized post state after a pool is destroyed.
class PostSetCleanupJob < ApplicationJob
  sidekiq_options queue: "default", lock: :until_executing, lock_ttl: 1.hour.to_i

  def perform(type, obj_id)
    case type.to_sym
    when :pool
      cleanup_pool(obj_id)
    else
      raise ArgumentError, "Invalid type: #{type.inspect}"
    end
  end

  private

  # Scoped on posts.pool_ids rather than the destroyed pool's post_ids snapshot,
  # so any post that still claims membership is cleaned even if the two drifted.
  def cleanup_pool(pool_id)
    stub = Struct.new(:id).new(pool_id)
    scope = Post.where("pool_ids @> ARRAY[?]::int[]", pool_id)

    # Pools check for whether the user account is older than 7 days.
    CurrentUser.as_system do
      scope.find_in_batches(batch_size: 1000) do |batch|
        Post.transaction do
          batch.each do |post|
            post.remove_pool!(stub)
            post.save!
          end
        end
      end
    end
  end
end
