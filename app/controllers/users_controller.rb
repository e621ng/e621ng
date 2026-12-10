# frozen_string_literal: true

class UsersController < ApplicationController
  respond_to :html, :json
  skip_before_action :api_check
  before_action :logged_in_only, only: %i[edit upload_limit update avatar_menu upload_tags]
  before_action :member_only, only: %i[custom_style]
  before_action :janitor_only, only: %i[toggle_uploads disable_uploads fix_counts toggle_karma_free disable_karma_free]
  before_action :admin_only, only: %i[flush_favorites]
  before_action :check_upload_disable_reason, only: %i[disable_uploads]
  before_action :check_karma_free_disable_reason, only: %i[disable_karma_free]

  def index
    if params[:name].present?
      redirect_to user_path(id: params[:name])
    else
      @users = User.search(search_params).includes(:user_status).paginate(params[:page], limit: params[:limit], search_count: params[:search])
      respond_with(@users) do |format|
        format.json do
          render json: UserBlueprint.render_as_hash(@users)
          expires_in params[:expiry].to_i.days if params[:expiry]
        end
      end
    end
  end

  def show
    if request.format.json?
      @user = User.includes(:user_status).find(User.name_or_id_to_id_forced(params[:id]))
    else
      @user = User.includes(:user_status, artists: [:tag]).find(User.name_or_id_to_id_forced(params[:id]))
      @presenter = UserPresenter.new(@user)

      if CurrentUser.user.is_staff?
        @staff_wikis = StaffWiki.joins(:references).where(references: { related_type: "User", related_id: @user.id }).distinct
      end
    end
    respond_with(@user) do |format|
      format.json { render json: UserBlueprint.render_as_hash(@user, view: :full) }
    end
  end

  def new
    unless CurrentUser.user.is_logged_out?
      return access_denied("You are already signed in") unless request.format.html?
      redirect_back_or_to(posts_path, notice: "You are already signed in")
      return
    end
    return access_denied("Signups are disabled") unless Danbooru.config.enable_signups?
    @user = User.new
    respond_with(@user)
  end

  def edit
    @user = User.find(CurrentUser.id)
    # Ensure that the DmailFilter actually loads
    @user.dmail_filter || @user.build_dmail_filter
    check_privilege(@user)
    respond_with(@user)
  end

  def me
    user = CurrentUser.user
    respond_with(user) do |format|
      format.json { render json: UserBlueprint.render_as_hash(user, view: :full) }
      format.html do
        next render_404 if user.is_logged_out?
        redirect_to(user_path(user))
      end
    end
  end

  def home
    @user = CurrentUser.user
  end

  def settings
    @user = CurrentUser.user
    # Logged-out users only see the device sections, which have nothing to protect
    check_privilege(@user) if @user.is_logged_in?

    render :edit
  end

  def search
  end

  def upload_limit
    @user = User.find(User.name_or_id_to_id_forced(params[:id]))
    @presenter = UserPresenter.new(@user)

    @page = WikiPage.titled("e621:upload_limit").presence || WikiPage.new(body: "Wiki page \"e621:upload_limit\" not found.")
    respond_with(@user) do |format|
      format.json { render json: UserBlueprint.render_as_hash(@user, view: :full) }
    end
  end

  # Toggles a user's ability to upload posts.
  #
  # If the uploads are being disabled, loads the page to accept the reason why (which is sent to
  # `disable_uploads`); otherwise, auto-enables them & redirects to the user's profile page.
  #
  # TODO: Add unit(/integration?) test
  def toggle_uploads
    @user = User.find(User.name_or_id_to_id_forced(params[:id]))
    # If the user's uploads are being turned off, then require a reason.
    unless @user.no_uploading
      return access_denied unless CurrentUser.can_view_staff_notes?
      @presenter = UserPresenter.new(@user)
      respond_with(@user)
      return
    end

    @user.no_uploading = !@user.no_uploading
    @user.save

    if @user.errors.any?
      flash[:notice] = @user.errors.full_messages.join("; ")
    else
      ModAction.log(:user_uploads_toggle, { user_id: @user.id, disabled: @user.no_uploading })
      flash[:notice] = "User uploads have been #{@user.no_uploading ? 'disabled' : 'enabled'}"
    end

    redirect_back_or_to user_path(@user)
  end

  # Disables a user's uploads. Destination for `toggle_uploads`.
  # ### Notes
  # This is structured to prevent odd fall-through behavior with redirects (see
  # [here](<https://jasongong83.medium.com/observations-about-redirect-to-and-return-in-rails-controller-actions-e9879776920e>)).
  # Redirects only change the response header:
  # * They don't return from the controller action
  # * Directly returning doesn't seem to work
  #
  # Using the `check_upload_disable_reason` `before_action` to create & validate the staff note and
  # ensure the user's uploads aren't already disabled circumvents this.
  #
  # TODO: Add unit(/integration?) test
  def disable_uploads
    @user = User.find(User.name_or_id_to_id_forced(params[:id]))
    @user.no_uploading = true
    @user.save

    if @user.errors.any?
      flash[:notice] = @user.errors.full_messages.join("; ")
    else
      ModAction.log(:user_uploads_toggle, { user_id: @user.id, disabled: @user.no_uploading })
      flash[:notice] = "User uploads have been disabled"
    end

    redirect_to user_path(@user)
  end

  def toggle_karma_free
    @user = User.find(User.name_or_id_to_id_forced(params[:id]))

    # Prevent disabling unlimited uploads for users who don't have enough upload karma to be eligible for it.
    if Danbooru.config.upload_karma_free_threshold.nil? || (!@user.no_karma_free && @user.upload_karma_level < Danbooru.config.upload_karma_free_threshold)
      flash[:notice] = "Error: This user does not have enough upload karma to be eligible for unlimited uploads"
      redirect_to user_path(@user)
      return
    end

    # If the user's karma-free status is being turned off, then require a reason.
    unless @user.no_karma_free
      return access_denied unless CurrentUser.can_view_staff_notes?
      @presenter = UserPresenter.new(@user)
      respond_with(@user)
      return
    end

    @user.no_karma_free = !@user.no_karma_free
    @user.save

    if @user.errors.any?
      flash[:notice] = @user.errors.full_messages.join("; ")
    else
      ModAction.log(:user_karma_free_toggle, { user_id: @user.id, disabled: @user.no_karma_free })
      flash[:notice] = "User unlimited uploads have been #{@user.no_karma_free ? 'disabled' : 'enabled'}"
    end

    redirect_back_or_to user_path(@user)
  end

  def disable_karma_free
    @user = User.find(User.name_or_id_to_id_forced(params[:id]))
    @user.no_karma_free = true
    @user.save

    if @user.errors.any?
      flash[:notice] = @user.errors.full_messages.join("; ")
    else
      ModAction.log(:user_karma_free_toggle, { user_id: @user.id, disabled: @user.no_karma_free })
      flash[:notice] = "User unlimited uploads have been disabled"
    end

    redirect_to user_path(@user)
  end

  def flush_favorites
    @user = User.find(User.name_or_id_to_id_forced(params[:id]))
    FlushFavoritesJob.perform_async(@user.id)
    ModAction.log(:user_flush_favorites, { user_id: @user.id })

    redirect_to user_path(@user)
  end

  def fix_counts
    @user = User.find(User.name_or_id_to_id_forced(params[:id]))

    @user.refresh_counts!
    flash[:notice] = "Counts have been refreshed"

    redirect_to user_path(@user)
  end

  def create
    raise User::PrivilegeError, "Already signed in" unless CurrentUser.user.is_logged_out?
    raise User::PrivilegeError, "Signups are disabled" unless Danbooru.config.enable_signups?
    User.transaction do
      @user = User.new(user_params(:create).merge({ last_ip_addr: request.remote_ip }))
      @user.validate_email_format = true
      @user.email_verification_key = User.generate_email_verification_key if Danbooru.config.enable_email_verification?
      if !Danbooru.config.enable_turnstile? || TurnstileVerifier.verify(params["cf-turnstile-response"], request.remote_ip)
        @user.save
        if @user.errors.empty?
          SessionCreator.new(request, session, cookies, nil, nil).establish(@user)
          if Danbooru.config.enable_email_verification?
            Maintenance::User::EmailConfirmationMailer.confirmation(@user).deliver_now
          end
        else
          flash[:notice] = "Sign up failed: #{@user.errors.full_messages.join('; ')}"
        end
        set_current_user
      else
        @user.errors.add(:base, "Captcha verification failed, please try again")
        flash[:notice] = "Sign up failed"
      end
      respond_with(@user)
    end
  rescue ::Mailgun::CommunicationError
    # The transaction rolled the UserSession row back along with the user.
    SessionCreator.clear_login(session, cookies)
    @user.errors.add(:email, "There was a problem with your email that prevented sign up")
    @user.id = nil
    flash[:notice] = "There was a problem with your email that prevented sign up"
    respond_with(@user)
  end

  def update
    @user = User.find(CurrentUser.id)
    @user.validate_email_format = true
    check_privilege(@user)
    @user.update(user_params(:update))
    if @user.errors.none? && @user.saved_change_to_bcrypt_password_hash? && CurrentUser.user_session
      # The model hook ended every other session; this one keeps going.
      session[:ph] = @user.password_token
    end
    respond_with(@user) do |format|
      format.html do
        # JSON requests (settings autosave) get the errors in the response body instead
        flash[:notice] = @user.errors.full_messages.join("; ") if @user.errors.any?
        redirect_back fallback_location: settings_users_path
      end
    end
  end

  def custom_style
    @css = CustomCss.parse(CurrentUser.user.custom_style)
    expires_in 10.years
  end

  def avatar_menu
    respond_to do |format|
      format.json do
        user = CurrentUser.user
        render json: {
          has_uploads: user.post_upload_count > 0,
          has_favorites: user.favorite_count > 0,
          has_sets: user.set_count > 0,
          has_comments: user.comment_count > 0,
          has_forums: user.forum_post_count > 0,
          has_blips: user.blip_count > 0,
        }
      end
    end
  end

  def upload_tags
    respond_to do |format|
      format.json do
        presenter = CurrentUser.presenter
        render json: {
          upload_tags: presenter.favorite_tags_with_types,
          recent_tags: presenter.recent_tags_with_types,
        }
      end
    end
  end

  private

  # Checks if the user's uploads are already disabled & if the reason is left blank.
  #
  # IDEA: Get errors showing up correctly (the green banner & empty error message box)
  # TODO: Gracefully handle API requests (& failures).
  def check_upload_disable_reason
    check_disable_reason(flag: :no_uploading, retry_path: :toggle_uploads_user_path, already_disabled_message: "Error: Their uploads are already disabled")
  end

  def check_karma_free_disable_reason
    check_disable_reason(flag: :no_karma_free, retry_path: :toggle_karma_free_user_path, already_disabled_message: "Error: Their unlimited uploads are already disabled")
  end

  def check_disable_reason(flag:, retry_path:, already_disabled_message:)
    return access_denied unless CurrentUser.can_view_staff_notes?
    @user = User.find(User.name_or_id_to_id_forced(params[:id]))
    # If the flag is already set, then this shouldn't be called.
    if @user.public_send(flag)
      flash[:notice] = already_disabled_message
      redirect_to user_path(@user)
      return
    end
    # If the flag is being turned on, then require a reason.
    if params.dig(:staff_note, :body).blank?
      flash[:notice] = "Error: You must include a reason to put in a staff note"
      redirect_to send(retry_path, @user)
    else
      @staff_note = StaffNote.create(params.fetch(:staff_note, {}).permit(%i[body]).merge({ user_id: @user.id }))
      if @staff_note.valid?
        flash[:notice] = "Staff Note added"
      else
        flash[:notice] = "Error: #{@staff_note.errors.full_messages.join('; ')}"
        redirect_back_or_to send(retry_path, @user)
      end
    end
  end

  def check_privilege(user)
    raise User::PrivilegeError unless user.id == CurrentUser.id || CurrentUser.is_admin?
  end

  def user_params(context)
    permitted_params = %i[
      password old_password password_confirmation
      comment_threshold default_image_size favorite_tags blacklisted_tags
      time_zone per_page custom_style description_collapsed_initially hide_comments

      receive_email_notifications enable_keyboard_navigation
      enable_privacy_mode disable_user_dmails blacklist_users show_post_statistics
      show_hidden_comments
      enable_auto_complete
      enable_safe_mode disable_responsive_mode
      forum_notification_dot
    ]

    permitted_params += [dmail_filter_attributes: %i[id words]]
    permitted_params += %i[profile_about profile_artinfo avatar_id] if CurrentUser.is_member?
    permitted_params += %i[enable_compact_uploader] if context != :create && CurrentUser.post_upload_count >= 10
    permitted_params += %i[name email] if context == :create

    user_input = params.require(:user)
    permitted = user_input.except(:blacklist_rules).permit(permitted_params).to_h
    if user_input.key?(:blacklist_rules)
      permitted["blacklist_rules"] = extract_blacklist_rules_param(user_input[:blacklist_rules])
    end
    permitted
  end

  def extract_blacklist_rules_param(raw)
    if raw.is_a?(String)
      begin
        raw = JSON.parse(raw)
      rescue JSON::ParserError
        return raw
      end
    end

    return raw unless raw.is_a?(Array)

    raw.map { |entry| extract_blacklist_rule_entry(entry) }
  end

  def extract_blacklist_rule_entry(entry)
    return entry.slice("name", "type", "lines") if entry.is_a?(Hash)
    return entry unless entry.is_a?(ActionController::Parameters)

    non_scalar_keys = %i[name type lines].select do |key|
      next false unless entry.key?(key)

      val = entry[key]
      key == :lines ? (!val.is_a?(Array) || val.any? { |line| !line.is_a?(String) }) : !(val.nil? || val.is_a?(String))
    end

    hash = entry.except(*non_scalar_keys).permit(:name, :type, lines: []).to_h
    non_scalar_keys.each do |key|
      val = entry[key]
      hash[key.to_s] = if val.is_a?(ActionController::Parameters)
                         {}
                       elsif val.is_a?(Array)
                         val.map { |item| item.is_a?(ActionController::Parameters) ? {} : item }
                       else
                         val
                       end
    end
    hash
  end

  def search_params
    permitted_params = %i[name_matches about_me avatar_id level min_level max_level can_approve_posts can_upload_free order]
    permitted_params += %i[can_karma_free] unless Danbooru.config.upload_karma_free_threshold.nil?
    permitted_params += %i[ip_addr email_matches] if CurrentUser.is_admin?
    permit_search_params permitted_params
  end
end
