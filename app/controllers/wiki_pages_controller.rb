# frozen_string_literal: true

class WikiPagesController < ApplicationController
  include ConditionalSearchCount

  respond_to :html, :json, :js
  before_action :member_only, except: %i[index search show show_or_new]
  before_action :admin_only, only: [:destroy]
  before_action :normalize_search_params, only: [:index]

  def index
    # Only enable COUNT for searches that actually narrow results, so sorting alone doesn't count every page
    search_params_for_count = search_count_params(
      narrowing: %i[id created_at updated_at title body_matches other_names_match creator_id creator_name parent other_names_present is_locked is_deleted],
      truthy: %i[hide_deleted],
    )

    @wiki_pages = WikiPage.search(search_params).paginate(params[:page], limit: params[:limit], search_count: search_params_for_count)
    respond_with(@wiki_pages) do |format|
      format.html do
        # The list colours each title by its tag's category and shows its post count
        ActiveRecord::Associations::Preloader.new(records: @wiki_pages, associations: :tag).call
        if params[:page].nil? || params[:page].to_i == 1
          if @wiki_pages.length == 1
            redirect_to(wiki_page_path(@wiki_pages.first))
          elsif @wiki_pages.empty? && params[:search][:title].present? && params[:search][:title] !~ /\*/
            redirect_to(wiki_pages_path(search: { title: "*#{params[:search][:title]}*" }))
          end
        end
      end
      format.json do
        render json: @wiki_pages.to_json
        expires_in params[:expiry].to_i.days if params[:expiry]
      end
    end
  end

  def show
    if params[:id] =~ /\A\d+\z/
      @wiki_page = WikiPage.find(params[:id])
    else
      @wiki_page = WikiPage.titled(params[:id])
    end

    if @wiki_page.present?
      if @wiki_page.parent.present?
        @wiki_redirect = WikiPage.titled(@wiki_page.parent)
      end
      respond_with(@wiki_page)
    elsif request.format.html?
      redirect_to show_or_new_wiki_pages_path(title: params[:id])
    else
      raise ActiveRecord::RecordNotFound
    end
  end

  def new
    @wiki_page = WikiPage.new(wiki_page_params(:create))
    # normalize eagerly so the has_one :tag lookup matches for prefilled titles
    @wiki_page.title = WikiPage.normalize_title(@wiki_page.title) if @wiki_page.title.present?
    respond_with(@wiki_page)
  end

  def edit
    if params[:id] =~ /\A\d+\z/
      @wiki_page = WikiPage.find(params[:id])
    else
      @wiki_page = WikiPage.titled(params[:id])
      if @wiki_page.nil? && request.format.symbol == :html
        redirect_to show_or_new_wiki_pages_path(title: params[:id])
        return
      end
    end
    ensure_can_edit(@wiki_page, CurrentUser.user)
    respond_with(@wiki_page)
  end

  def search
  end

  def create
    @wiki_page = WikiPage.create(wiki_page_params(:create))
    respond_with(@wiki_page)
  end

  def update
    @wiki_page = WikiPage.find(params[:id])
    ensure_can_edit(@wiki_page, CurrentUser.user)
    @wiki_page.update(wiki_page_params(:update))
    respond_with(@wiki_page)
  end

  def destroy
    @wiki_page = WikiPage.find(params[:id])
    @wiki_page.destroy
    if @wiki_page.errors.none?
      flash[:notice] = "Page destroyed"
    else
      flash[:notice] = @wiki_page.errors.full_messages.join("; ")
    end
    respond_with(@wiki_page)
  end

  def revert
    @wiki_page = WikiPage.find(params[:id])
    ensure_can_edit(@wiki_page, CurrentUser.user)
    @version = @wiki_page.versions.find(params[:version_id])
    @wiki_page.revert_to!(@version)
    flash[:notice] = "Page was reverted"
    respond_with(@wiki_page)
  end

  def show_or_new
    params[:title] = params[:title].to_s
    @wiki_page = WikiPage.titled(params[:title])
    if @wiki_page
      redirect_to wiki_page_path(@wiki_page)
    else
      @wiki_page = WikiPage.new(title: WikiPage.normalize_name(params[:title] || ""))
      respond_with(@wiki_page)
    end
  end

  private

  def ensure_can_edit(page, user)
    return if user.is_staff?
    raise User::PrivilegeError, "Wiki page is locked." if page.is_locked
  end

  def normalize_search_params
    if params[:title].is_a?(String)
      params[:search] = ActionController::Parameters.new unless params[:search].is_a?(ActionController::Parameters)
      params[:search][:title] = params.delete(:title)
    end
  end

  def wiki_page_params(context)
    # category_id and category_is_locked are deprecated: still permitted so API
    # clients don't get rejected, but ignored. Category changes go through tags#update.
    permitted_params = %i[body category_id edit_reason featured_posts_string]
    permitted_params += %i[parent] if CurrentUser.is_privileged?
    permitted_params += %i[is_locked is_deleted skip_secondary_validations] if CurrentUser.is_staff?
    permitted_params += %i[category_is_locked] if CurrentUser.is_admin?
    permitted_params += %i[title] if context == :create || CurrentUser.is_staff?

    params.fetch(:wiki_page, {}).permit(permitted_params).except(:category_id, :category_is_locked)
  end
end
