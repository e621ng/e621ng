# frozen_string_literal: true

# Backfills users.blacklist_rules from legacy users.blacklisted_tags for users whose
# blacklist_rules is still empty.
#
# Only rows with empty blacklist_rules and non-blank blacklisted_tags are processed,
# so the run is resumable and idempotent.
module Fixes
  class BackfillUserBlacklistRules
    BATCH_SIZE = 1_000

    def self.run
      updated = 0

      User.without_timeout do
        scope = User.where("blacklist_rules = '[]'::jsonb AND blacklisted_tags IS NOT NULL AND blacklisted_tags ~ '\\S'")
        scope.in_batches(of: BATCH_SIZE) do |batch|
          rows = batch.pluck(:id, :blacklisted_tags).filter_map do |id, text|
            rules = User.blacklist_rules_from_legacy(text)
            next if rules.empty?

            [id, rules.to_json]
          end

          if rows.any?
            values_sql = rows.map do |id, rules_json|
              ApplicationRecord.sanitize_sql(["(?, ?::jsonb)", id, rules_json])
            end.join(", ")

            updated += User.connection.update(
              "UPDATE users SET blacklist_rules = v.rules FROM (VALUES #{values_sql}) AS v(id, rules) WHERE users.id = v.id",
            )
          end

          sleep(0.1) # bound replica lag / let autovacuum breathe

          puts "Updated #{updated} users" unless Rails.env.test?
        end
      end

      puts "Done. Updated #{updated} users" unless Rails.env.test?
    end
  end
end

Fixes::BackfillUserBlacklistRules.run unless Rails.env.test?
