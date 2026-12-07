# frozen_string_literal: true

class DmailsController < ApplicationController
  respond_to :html
  respond_to :json, except: %i[new create]
  before_action :member_only

  def index
    if params[:folder] && params[:set_default_folder]
      cookies.permanent[:dmail_folder] = params[:folder]
    end
    @show_deleted = CurrentUser.is_staff? && params.dig(:search, :is_deleted).to_s.truthy?
    @query = (@show_deleted ? Dmail.deleted : Dmail.active).visible.search(search_params).includes(:to, :from)
    @dmails = @query.paginate(params[:page], limit: params[:limit])

    respond_with @dmails.to_json
  end

  def show
    @dmail = Dmail.find(params[:id])
    check_privilege(@dmail, params[:key])
    respond_with(@dmail) do |format|
      format.html do
        @dmail.mark_as_read! if !@dmail.is_read && @dmail.owner_id == CurrentUser.user.id
      end
    end
  end

  # TODO: Test endpoint with key
  def new
    if params[:respond_to_id]
      parent = Dmail.find(params[:respond_to_id])
      check_privilege(parent, params[:key])
      @dmail = parent.build_response(forward: params[:forward])
    else
      @dmail = Dmail.new(create_params)
    end

    respond_with(@dmail)
  end

  def create
    @dmail = Dmail.create_split(create_params)
    respond_with(@dmail)
  end

  def destroy
    @dmail = Dmail.find(params[:id])
    check_privilege(@dmail)
    check_is_owner(@dmail)
    @dmail.mark_as_read!
    @dmail.update_column(:is_deleted, true)
    respond_to do |format|
      format.html { redirect_to(dmails_path, notice: "Message deleted") }
      format.json
    end
  end

  def undelete
    @dmail = Dmail.find(params[:id])
    check_privilege(@dmail)
    check_is_owner(@dmail)
    raise User::PrivilegeError unless CurrentUser.is_staff?
    @dmail.update_column(:is_deleted, false)
    # Deleting marks messages read; only legacy rows can come back unread
    CurrentUser.user.recalculate_unread_dmail_count! unless @dmail.is_read?
    respond_to do |format|
      format.html { redirect_to(dmail_path(@dmail), notice: "Message restored") }
      format.json
    end
  end

  def mark_as_read
    @dmail = Dmail.find(params[:id])
    check_privilege(@dmail)
    check_is_owner(@dmail)
    @dmail.mark_as_read!
    respond_to do |format|
      format.html { redirect_to(dmails_path, notice: "Message marked as read") }
      format.json
    end
  end

  def mark_as_unread
    @dmail = Dmail.find(params[:id])
    check_privilege(@dmail)
    check_is_owner(@dmail)
    raise User::PrivilegeError, "Deleted messages cannot be marked as unread" if @dmail.is_deleted?
    @dmail.mark_as_unread!
    respond_to do |format|
      format.html { redirect_to(dmails_path, notice: "Message marked as unread") }
      format.json
    end
  end

  def mark_all_as_read
    Dmail.visible.unread.each do |x|
      x.update_column(:is_read, true)
    end
    CurrentUser.user.update_columns(unread_dmail_count: 0)

    respond_to do |format|
      format.html { redirect_to dmails_path, notice: "All messages marked as read" }
      format.json
    end
  end

  def bulk_delete
    count = Dmail.visible.active.where(id: bulk_ids).update_all(is_read: true, is_deleted: true)
    CurrentUser.user.recalculate_unread_dmail_count! if count > 0

    respond_to do |format|
      format.html { redirect_back_or_to(dmails_path, notice: "#{count} #{'message'.pluralize(count)} deleted") }
      format.json { render json: { deleted: count } }
    end
  end

  private

  def check_privilege(dmail, key = nil)
    # Deleted messages are only retrievable by staff
    raise ActiveRecord::RecordNotFound if dmail.is_deleted? && !CurrentUser.is_staff?
    raise User::PrivilegeError unless dmail.visible_to?(CurrentUser.user, key)
  end

  # Accepts ids[]=1&ids[]=2 (form) or ids=1,2 (API)
  def bulk_ids
    ids = params[:ids]
    ids = ids.split(",") if ids.is_a?(String)
    return [] unless ids.is_a?(Array)
    ids.map(&:to_i).select(&:positive?).uniq.first(Danbooru.config.max_per_page)
  end

  def check_is_owner(dmail)
    raise User::PrivilegeError unless dmail.owner_id == CurrentUser.user.id
  end

  def create_params
    params.fetch(:dmail, {}).permit(:title, :body, :to_name, :to_id)
  end
end
