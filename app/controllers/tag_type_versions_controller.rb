# frozen_string_literal: true

class TagTypeVersionsController < ApplicationController
  respond_to :html, :json

  def index
    @tag_versions = TagTypeVersion.search(params[:search]).paginate(params[:page], limit: params[:limit])

    respond_with(@tag_versions) do |format|
      format.html do
        # The list colours each tag by its category and links its creator
        ActiveRecord::Associations::Preloader.new(records: @tag_versions, associations: %i[tag creator]).call
      end
    end
  end
end
