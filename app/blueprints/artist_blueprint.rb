# frozen_string_literal: true

class ArtistBlueprint < Blueprinter::Base
  identifier :id

  fields :name, :creator_id, :is_active, :group_name, :created_at, :updated_at,
         :other_names, :linked_user_id, :is_locked, :notes

  association :urls, blueprint: ArtistUrlBlueprint

  view :with_domains do
    field :domains
  end
end
