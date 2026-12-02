# frozen_string_literal: true

class ApplicationController < ActionController::Base
  class APIThrottled < StandardError; end
  class FeatureUnavailable < StandardError; end
  class ParamTooLongError < StandardError; end

  # Max byte length of a GET/HEAD parameter value. GET params are normally bounded by the URL-length
  # cap, but POST + `X-HTTP-Method-Override: GET` can smuggle an oversized value in via the body. See E6SEC-101.
  MAX_GET_PARAMETER_LENGTH = 16.kilobytes

  # CSRF is skipped only for API-authenticated requests (clients that don't support CSRF tokens).
  #
  # Header auth (Authorization: Basic/Bearer) is skipped unconditionally, because it cannot be used
  # to forge a request in the victim's name:
  #   - Bearer is structurally CSRF-immune: browsers never auto-attach it, and cross-site JS that
  #     sets an Authorization header triggers a CORS preflight the attacker's origin can't satisfy.
  #   - Basic CAN reach us cross-site (e.g. a navigation to https://user:pass@host/ still sends the
  #     header in Chrome/Firefox — do NOT rely on browsers stripping it), but the credentials are
  #     attacker-supplied, so the request runs as the attacker, not the victim. Basic would only
  #     become victim-ambient if browsers had cached Basic credentials for this origin, which never
  #     happens here: browser login is cookie-based and we never send a `WWW-Authenticate: Basic`
  #     challenge, so browsers are never prompted to cache/auto-resend Basic for us.
  #
  # Param auth (login/api_key) IS forgeable: a hidden cross-site <form> can submit those fields.
  # A browser always attaches a cross-origin Origin header to such a submission, so we additionally
  # require the request to be same-origin (or origin-less, i.e. non-browser) before skipping.
  skip_forgery_protection if: -> do
    loader = SessionLoader.new(request)
    loader.has_header_authentication? ||
      (loader.has_login_param_authentication? && loader.same_origin_request?)
  end

  class_attribute :oauth_scope_allowlist, instance_accessor: false, default: []

  # Lets OAuth bearer tokens with a narrow scope (instead of `full`) reach the given actions.
  #   allow_oauth_scopes :wrapped, only: %i[show]
  def self.allow_oauth_scopes(*scopes, only:)
    actions = Array(only).map(&:to_s)
    entries = scopes.map(&:to_s).product(actions)
    self.oauth_scope_allowlist = oauth_scope_allowlist + entries
  end

  before_action :reset_current_user
  before_action :sanitize_params
  before_action :sanitize_cookies
  before_action :set_current_user
  around_action :set_time_zone
  before_action :check_oversized_get_params
  before_action :validate_pagination_param_types
  before_action :normalize_search
  before_action :api_check
  before_action :check_valid_username
  after_action :reset_current_user
  layout "default"

  include TitleHelper
  include DeferredPosts
  include RenderPartialSafely
  helper_method :deferred_post_ids, :deferred_posts

  rescue_from Exception, with: :rescue_exception
  rescue_from User::PrivilegeError, with: :access_denied
  rescue_from ActionController::UnpermittedParameters, with: :access_denied

  # This is raised on requests to `/blah.js`. Rails has already rendered StaticController#not_found
  # here, so calling `rescue_exception` would cause a double render error.
  rescue_from ActionController::InvalidCrossOriginRequest, with: -> {}

  # Raised when HTTP_CLIENT_IP, HTTP_FORWARDED and HTTP_X_FORWARDED_FOR disagree.
  # Likely scanner probes. Not actionable - no need to send these to the exception log.
  rescue_from ActionDispatch::RemoteIp::IpSpoofAttackError, with: -> {
    Rails.logger.warn("IP spoof attempt: CLIENT_IP=#{request.env['HTTP_CLIENT_IP'].inspect} FORWARDED=#{request.env['HTTP_FORWARDED'].inspect} XFF=#{request.env['HTTP_X_FORWARDED_FOR'].inspect} UA=#{request.user_agent.inspect}")
    head 400
  }

  def check_valid_username
    return if params[:controller] == "user_name_change_requests"

    if request.format.html? && CurrentUser.user.name_error
      redirect_to new_user_name_change_request_path
    end
  end

  protected

  def sanitize_params
    sanitize_hash = ->(hash) do
      hash.each do |key, value|
        hash[key] = case value
                    when String
                      # Remove invalid UTF-8 sequences and null bytes
                      value.scrub("").delete("\u0000")
                    when Hash, ActionController::Parameters
                      sanitize_hash.call(value)
                    when Array
                      value.map { |v| v.is_a?(String) ? v.scrub("").delete("\u0000") : v }
                    else
                      value
                    end
      end
    end

    sanitize_hash.call(params)
  end

  # The ParameterSanitizer middleware scrubs the raw, still-URL-encoded Cookie header,
  # but Rails percent-decodes cookie values afterwards. Decoding can reintroduce invalid
  # UTF-8 bytes or null bytes (e.g. `nmm=%FF`), which then blow up later when something
  # calls a string operation such as `blank?`/`present?` on the value while rendering.
  # This mirrors sanitize_params for the decoded cookie jar.
  def sanitize_cookies
    scrubbed = {}
    cookies.each do |key, value|
      next unless value.is_a?(String)
      next if value.valid_encoding? && value.exclude?("\u0000")

      scrubbed[key] = value.scrub("").delete("\u0000")
    end
    cookies.update(scrubbed) if scrubbed.any?
  end

  def api_check
    if CurrentUser.user.is_logged_in? && !request.get? && !request.head?
      throttled = CurrentUser.user.token_bucket.throttled?
      headers["X-Api-Limit"] = CurrentUser.user.token_bucket.cached_count.to_s

      raise APIThrottled if throttled
    end

    true
  end

  def rescue_exception(exception)
    @exception = exception

    # If InvalidAuthenticityToken was raised, CurrentUser isn't set so we have to do it here manually.
    CurrentUser.user ||= User.anonymous

    case exception
    when ProcessingError
      render_expected_error(400, exception)
    when APIThrottled
      render_expected_error(429, "Throttled: Too many requests")
    when ActiveRecord::QueryCanceled
      render_error_page(500, exception, message: "The database timed out running your query.")
    when ActionDispatch::Http::Parameters::ParseError, ActionController::BadRequest, PostVersion::UndoError
      render_error_page(400, exception)
    when SessionLoader::InsufficientScope
      response.set_header("WWW-Authenticate", %(Bearer error="insufficient_scope", scope="#{exception.required_scope}"))
      render_expected_error(401, "Insufficient scope")
    when SessionLoader::LevelBelowMinimum
      response.set_header("WWW-Authenticate", %(Bearer error="invalid_token", error_description="user level below application minimum"))
      render_expected_error(401, "Account level below application minimum")
    when SessionLoader::SessionInvalid
      SessionCreator.clear_login(session, cookies)
      render_expected_error(401, exception.message)
    when SessionLoader::AuthenticationFailure
      # Failed API credentials leave the cookie login alone (E6SEC-506).
      render_expected_error(401, exception.message)
    when ActionController::InvalidAuthenticityToken
      render_expected_error(403, "ActionController::InvalidAuthenticityToken. Did you properly authorize your request?")
    when ActiveRecord::RecordNotFound
      render_404
    when ActionController::RoutingError
      render_error_page(405, exception)
    when ActionController::UnknownFormat, ActionView::MissingTemplate
      render_unsupported_format
    when Danbooru::Paginator::PaginationError
      render_expected_error(410, exception.message)
    when ParamTooLongError, TagQuery::CountExceededError, TagQuery::DepthExceededError, TagQuery::InvalidTagError, ParseValue::InvalidDateError, PostSet::PostLimitError
      render_expected_error(422, exception.message)
    when Regexp::TimeoutError
      # See TagQuery.group_depth_exceeded?
      # Show a cheap 422 for a malformed/abusive search that blows up a regex.
      render_expected_error(422, "Your query was too complex to process. Try simplifying it.")
    when FeatureUnavailable
      render_expected_error(400, "This feature isn't available")
    when PG::ConnectionBad
      render_error_page(503, exception, message: "The database is unavailable. Try again later.")
    when ActionController::ParameterMissing
      render_expected_error(400, exception.message)
    when BCrypt::Errors::InvalidHash
      render_expected_error(400, "You must reset your password.")
    when OpenSearch::Transport::Transport::Errors::InternalServerError
      if exception.message.include?("time_exceeded_exception")
        render_expected_error(422, "The search timed out. Try using fewer or simpler tags.")
      else
        render_error_page(500, exception)
      end
    when OpenSearch::Transport::Transport::Errors::BadRequest
      if exception.message.include?("maxClauseCount")
        render_expected_error(422, "Your query was too complex to process. Try simplifying it.")
      else
        render_error_page(500, exception)
      end
    else
      render_error_page(500, exception)
    end
  end

  def render_404 # rubocop:disable Naming/VariableNumber
    respond_to do |fmt|
      fmt.html do
        render "static/404", formats: %i[html atom], status: 404
      end
      fmt.json do
        render json: { success: false, reason: "not found" }, status: 404
      end
      fmt.any do
        render_unsupported_format
      end
    end
  end

  def render_unsupported_format
    render_expected_error(406, "#{request.format} is not a supported format for this page", format: :html)
  end

  def render_expected_error(status, message, format: request.format.symbol)
    format = :html unless format.in?(%i[html json atom])
    @message = message
    render "static/error", status: status, formats: format
  end

  def render_error_page(status, exception, message: exception.message, format: request.format.symbol)
    @exception = exception
    @expected = status < 500
    @message = message.encode("utf-8", invalid: :replace, undef: :replace)
    @backtrace = Rails.backtrace_cleaner.clean(@exception.backtrace)
    format = :html unless format.in?(%i[html json atom])

    if !CurrentUser.user.is_staff? && message == exception.message
      @message = "An unexpected error occurred."
    end

    DanbooruLogger.log(@exception, expected: @expected)
    log = ExceptionLog.add(exception, CurrentUser.id, request) unless @expected
    @log_code = log&.code
    render "static/error", status: status, formats: format
  end

  def access_denied(exception = nil)
    previous_url = params[:url] || request.fullpath
    @message = "Access Denied: #{exception}" if exception.is_a?(String)
    @message ||= exception&.message || "Access Denied"

    respond_to do |fmt|
      fmt.html do
        if CurrentUser.user.is_logged_out?
          if request.get?
            redirect_to new_session_path(url: previous_url), notice: @message
          else
            redirect_to new_session_path, notice: @message
          end
        else
          render template: "static/access_denied", status: 403
        end
      end
      fmt.json do
        render json: { success: false, reason: @message }.to_json, status: 403
      end
    end
  end

  def allowed_oauth_scopes
    self.class.oauth_scope_allowlist.filter_map { |scope, action| scope if action == action_name }
  end

  def set_current_user
    SessionLoader.new(request, allowed_oauth_scopes: allowed_oauth_scopes).load
    session.send(:load!) unless session.send(:loaded?)
  end

  def set_time_zone(&)
    time_zone = ActiveSupport::TimeZone[params[:time_zone].presence.to_s] ||
                ActiveSupport::TimeZone[CurrentUser.user.time_zone]
    Time.use_zone(time_zone || "UTC", &)
  end

  def reset_current_user
    CurrentUser.user = nil
    CurrentUser.ip_addr = nil
    CurrentUser.safe_mode = CurrentSite.safe_mode?
    CurrentUser.oauth_token = nil
    CurrentUser.user_session = nil
  end

  def requires_reauthentication
    return redirect_to(new_session_path(url: request.fullpath)) if CurrentUser.user.is_logged_out?
    # The timestamp belongs to the cookie login, not to API credentials on this request.
    unless session[:user_id] == CurrentUser.id && SessionLoader.recently_authenticated?(session)
      if request.get?
        return_to = request.fullpath
      else
        # If the request is not a GET, we can't redirect back to it after reauthentication.
        # Redirecting back to the referer is the next best option, although that would lose
        # any form data and query params.
        begin
          return_to = URI.parse(request.referer.to_s).path.presence
        rescue URI::InvalidURIError
          return_to = nil
        end
      end
      redirect_to(confirm_password_session_path(url: return_to))
    end
  end

  def user_access_check(method)
    if !CurrentUser.user.send(method) || IpBan.is_banned?(CurrentUser.ip_addr)
      access_denied
    end
  end

  # These method names are misleading.
  # For example, `janitor_only` does not mean "only janitors can access this", it means "janitors and above can access this".
  # This is a legacy naming convention that would require a large refactor to change, so we are stuck with it.
  UserLevel::ROLES.each do |role|
    define_method("#{role}_only") do
      user_access_check("is_#{role}?")
    end
  end

  %i[is_bd_staff is_bd_auditor can_view_staff_notes can_handle_takedowns can_edit_avoid_posting_entries can_manage_oauth_applications].each do |role|
    define_method("#{role}_only") do
      user_access_check("#{role}?")
    end
  end

  %i[approver].each do |role|
    define_method("#{role}_only") do
      user_access_check("is_#{role}?")
    end
  end

  def logged_in_only
    if CurrentUser.user.is_logged_out? || IpBan.is_banned?(CurrentUser.ip_addr)
      access_denied("Must be logged in")
    end
  end

  def reject_api_key_auth
    if CurrentUser.api_key.present?
      render_expected_error(:forbidden, "This action requires browser authentication")
    end
  end

  def reject_bearer_auth
    if CurrentUser.oauth_token.present?
      render_expected_error(:forbidden, "This action requires browser authentication")
    end
  end

  # Reject GET/HEAD requests whose parameter values exceed MAX_GET_PARAMETER_LENGTH, recursing into
  # arrays and nested params. Guards against oversized values smuggled in via `X-HTTP-Method-Override: GET`.
  def check_oversized_get_params
    return unless request.get? || request.head?

    params.except(:controller, :action, :format).each do |name, value|
      check_param_length!(name.to_s, value)
    end
  end

  def check_param_length!(name, value)
    case value
    when String
      raise ParamTooLongError, "#{name} parameter is too long (max: #{MAX_GET_PARAMETER_LENGTH} bytes)" if value.bytesize > MAX_GET_PARAMETER_LENGTH
    when ActionController::Parameters
      value.each_value { |item| check_param_length!(name, item) }
    when Array
      value.each { |item| check_param_length!(name, item) }
    end
  end

  # Reject pagination params that aren't scalars. Several call sites read
  # params[:page] / params[:limit] directly (e.g. `.to_i`, conditionals, redirect
  # helpers) before pagination runs, so a hash or array here would either crash
  # or get silently mishandled. The paginator does its own value validation —
  # this guard only enforces the type contract.
  def validate_pagination_param_types
    page = params[:page]
    unless page.nil? || page.is_a?(String) || page.is_a?(Numeric)
      raise Danbooru::Paginator::PaginationError, "Invalid page number."
    end

    limit = params[:limit]
    unless limit.nil? || limit.is_a?(String) || limit.is_a?(Numeric)
      raise Danbooru::Paginator::PaginationError, "Invalid limit."
    end
  end

  # Remove blank `search` params from the url.
  #
  # /tags?search[name]=touhou&search[category]=&search[order]=
  # => /tags?search[name]=touhou
  def normalize_search
    return unless request.get? || request.head?

    # Coerce top-level params that must be scalars — reject hashes, unwrap single-element arrays.
    # NOTE: :page and :limit are intentionally excluded here. Their type is enforced by
    # validate_pagination_param_types, and the paginator validates the values themselves.
    %i[q id user_id expiry].each do |key|
      next unless params.key?(key)
      params[key] = case params[key]
                    when String, Numeric then params[key]
                    when Array           then params[key].first.is_a?(String) ? params[key].first : nil
                    end
    end

    params[:search] ||= ActionController::Parameters.new

    deep_reject_blank = ->(hash) do
      hash.reject { |_k, v| v.blank? || (v.is_a?(Hash) && deep_reject_blank.call(v).blank?) }
    end
    if params[:search].is_a?(ActionController::Parameters)
      nonblank_search_params = deep_reject_blank.call(params[:search])
      # Reject non-scalar values (e.g. {"$eq": "x"} hashes injected by probing tools).
      nonblank_search_params = nonblank_search_params.select { |_, v| v.is_a?(String) || v.is_a?(Numeric) || v.is_a?(TrueClass) || v.is_a?(FalseClass) }
    else
      nonblank_search_params = ActionController::Parameters.new
    end

    if nonblank_search_params != params[:search]
      params[:search] = nonblank_search_params
      redirect_to url_for(params: params.except(:controller, :action, :index).permit!)
    end
  end

  def search_params
    params.fetch(:search, {}).permit!
  end

  def permit_search_params(permitted_params)
    params.fetch(:search, {}).permit(%i[id created_at updated_at] + permitted_params)
          .select { |_, v| v.is_a?(String) || v.is_a?(Numeric) || v.is_a?(TrueClass) || v.is_a?(FalseClass) }
  end
end
