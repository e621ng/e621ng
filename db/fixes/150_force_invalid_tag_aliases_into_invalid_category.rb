# frozen_string_literal: true

module Fixes
  class ForceInvalidTagAliasesIntoInvalidCategory
    def self.run
      antecedents = TagAlias.active.where(consequent_name: Danbooru.config.invalid_tag_name).select(:antecedent_name)
      tags = Tag.where(name: antecedents).where.not(category: Tag.categories.invalid)
      puts "Moving #{tags.count} tags aliased to #{Danbooru.config.invalid_tag_name} into the invalid category."
      CurrentUser.as_system do
        tags.find_each do |tag|
          puts "Failed to update #{tag.name}: #{tag.errors.full_messages.join('; ')}" unless tag.update(category: Tag.categories.invalid)
        end
      end
      puts "Done."
    end
  end
end

Fixes::ForceInvalidTagAliasesIntoInvalidCategory.run unless Rails.env.test?
