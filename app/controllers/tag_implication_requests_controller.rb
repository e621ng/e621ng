# frozen_string_literal: true

class TagImplicationRequestsController < ApplicationController
  before_action :member_only
  before_action :ensure_lockdown_disabled

  def new
  end

  def check
    render json: TagRelationshipRequestCheck.new(TagImplication, params[:antecedent_name], params[:consequent_name])
  end

  def create
    @tag_implication_request = TagImplicationRequest.new(tir_params)
    @tag_implication_request.create

    if @tag_implication_request.invalid?
      render :action => "new"
    elsif @tag_implication_request.forum_topic
      redirect_to forum_topic_path(@tag_implication_request.forum_topic)
    else
      redirect_to tag_implication_path(@tag_implication_request.tag_relationship)
    end
  end

  private

  def tir_params
    permitted = %i[antecedent_name consequent_name reason]
    permitted += [:skip_forum] if CurrentUser.is_admin?
    params.require(:tag_implication_request).permit(permitted)
  end

  def ensure_lockdown_disabled
    access_denied if Security::Lockdown.aiburs_disabled? && !CurrentUser.is_staff?
  end
end
