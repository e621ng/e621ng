# frozen_string_literal: true

class PostVersionsController < ApplicationController
  before_action :member_only, except: [:index]
  respond_to :html, :json
  respond_to :js, only: [:undo]

  def index
    @post_versions = PostVersion.search(search_params).paginate(params[:page], limit: params[:limit], max_count: 10_000, search_count: params[:search], includes: [:updater, { post: [:versions] }])
    PostVersion.preload_tag_categories!(@post_versions)
    if CurrentUser.is_staff?
      ids = @post_versions&.map(&:id)
      @latest = { params: request.query_parameters.merge("page" => "b#{ids[0] + 1}") } if ids.present?
    end
    respond_with(@post_versions)
  end

  def undo
    can_edit = CurrentUser.can_post_edit_with_reason
    raise User::PrivilegeError, "Updater #{User.throttle_reason(can_edit)}" unless can_edit == true

    @post_version = PostVersion.find(params[:id])
    @post_version.undo!
    @post_version.post.queue_tag_vandalism_check
  end

  def hide
    raise User::PrivilegeError unless CurrentUser.is_bd_staff?

    @post_version = PostVersion.find(params[:id])
    if @post_version.is_hidden?
      flash[:notice] = "Post version #{@post_version.id} is already hidden."
      redirect_to_versions_for(@post_version)
      return
    end

    @post_version.update_columns(is_hidden: true)
    ModAction.log(:post_version_hide, { version: @post_version.version, post_id: @post_version.post_id })

    redirect_to_versions_for(@post_version)
  end

  def unhide
    raise User::PrivilegeError unless CurrentUser.is_bd_staff?

    @post_version = PostVersion.find(params[:id])
    unless @post_version.is_hidden?
      flash[:notice] = "Post version #{@post_version.id} is not hidden."
      redirect_to_versions_for(@post_version)
      return
    end

    @post_version.update_columns(is_hidden: false)
    ModAction.log(:post_version_unhide, { version: @post_version.version, post_id: @post_version.post_id })

    redirect_to_versions_for(@post_version)
  end

  private

  def redirect_to_versions_for(post_version)
    redirect_back fallback_location: post_versions_path(search: { post_id: post_version.post_id })
  end
end
