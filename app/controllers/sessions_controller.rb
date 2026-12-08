# frozen_string_literal: true

class SessionsController < ApplicationController
  # Logging in can be the first hop of an OAuth flow: the form POSTs here, we redirect to
  # /oauth/authorize, and when consent is skipped that redirects straight to the client.
  # Browsers enforce form-action across the whole redirect chain, so these pages must allow
  # the client's origin (only for a redirect_uri registered to that client).
  # See also config/initializers/doorkeeper_authorization_csp.rb.
  content_security_policy only: %i[new totp] do |policy|
    origin = oauth_client_origin(action_name == "totp" ? session[:totp_url] : params[:url])
    policy.form_action(*policy.directives["form-action"], origin) if origin
  end

  def new
    @user = User.new
  end

  def create
    sparams = params.fetch(:session, {}).slice(:url, :name, :password, :remember)
    if login_limiter.throttled?
      DanbooruLogger.add_attributes("user.login" => "rate_limited")
      respond_to do |fmt|
        fmt.html { redirect_to(new_session_path, notice: "Too many login attempts. Try again later.") }
        fmt.json { render(json: { error: "Too many login attempts. Try again later." }, status: 429) }
      end
      return
    end
    account_limiter = account_limiter_for(sparams[:name])
    if account_limiter&.throttled? && !known_ip?(sparams[:name]) && reject_throttled_account?(sparams[:url])
      return
    end

    session_creator = SessionCreator.new(request, session, cookies, sparams[:name], sparams[:password], sparams[:remember].to_s.truthy?)
    url = local_redirect_path(sparams[:url])

    case session_creator.authenticate(url: url)
    when :succeeded
      account_limiter&.reset!
      DanbooruLogger.add_attributes("user.login" => "success")
      respond_to do |fmt|
        fmt.html { redirect_to(url || posts_path) }
        fmt.json { render(json: { url: url || posts_path }) }
      end
    when :totp_required
      account_limiter&.reset!
      DanbooruLogger.add_attributes("user.login" => "totp_challenge")
      respond_to do |fmt|
        fmt.html { redirect_to(totp_session_path) }
        fmt.json { render(json: { error: "Two-factor authentication required. Log in through the website, or use an API key for scripts.", code: "totp_required", url: totp_session_path }, status: 401) }
      end
    else
      login_limiter.hit!
      account_limiter&.hit!
      DanbooruLogger.add_attributes("user.login" => "fail")
      respond_to do |fmt|
        fmt.html { redirect_back(fallback_location: new_session_path, allow_other_host: false, notice: "Username / Password was incorrect.") }
        fmt.json { render(json: { error: "Username / Password was incorrect." }, status: 401) }
      end
    end
  end

  def totp
    @user = session_creator.challenge_user
    redirect_to(new_session_path, notice: "Your login attempt has expired. Please log in again.") if @user.nil?
  end

  def verify_totp
    creator = session_creator
    user = creator.challenge_user
    if user.nil?
      respond_to do |fmt|
        fmt.html { redirect_to(new_session_path, notice: "Your login attempt has expired. Please log in again.") }
        fmt.json { render(json: { error: "Your login attempt has expired. Please log in again.", code: "challenge_expired" }, status: 401) }
      end
      return
    end

    # 2FA was removed mid-challenge (staff reset, or self-disable in another session).
    # Checked before the rate limiter: nothing to guess here.
    if user.totp.nil?
      url = creator.complete_challenge(user)
      DanbooruLogger.add_attributes("user.login" => "totp_removed")
      respond_to do |fmt|
        fmt.html { redirect_to(url || posts_path) }
        fmt.json { render(json: { url: url || posts_path }) }
      end
      return
    end

    totp_limiter = UserTotp.rate_limiter(user)
    if totp_limiter.throttled?
      DanbooruLogger.add_attributes("user.login" => "totp_rate_limited")
      respond_to do |fmt|
        fmt.html { redirect_to(totp_session_path, notice: "Too many attempts. Try again later.") }
        fmt.json { render(json: { error: "Too many attempts. Try again later." }, status: 429) }
      end
      return
    end

    result = user.totp.verify_code!(params.dig(:totp, :code))
    if result
      url = creator.complete_challenge(user)
      DanbooruLogger.add_attributes("user.login" => "totp_success")
      if result == :backup_code
        Maintenance::User::TotpMailer.backup_code_used(user, user.totp.backup_code_digests.size).deliver_now
      end
      respond_to do |fmt|
        fmt.html { redirect_to(url || posts_path) }
        fmt.json { render(json: { url: url || posts_path }) }
      end
    else
      totp_limiter.hit!
      DanbooruLogger.add_attributes("user.login" => "totp_fail")
      respond_to do |fmt|
        fmt.html do
          @user = user
          flash.now[:notice] = "Verification code was incorrect."
          render(:totp)
        end
        fmt.json { render(json: { error: "Verification code was incorrect." }, status: 401) }
      end
    end
  end

  def destroy
    CurrentUser.user_session&.revoke!("logout")
    session_creator.clear_login
    session_creator.clear_challenge
    redirect_back_or_to(root_path, allow_other_host: false, notice: "You are now logged out")
  end

  def confirm_password
  end

  private

  # Failures are measured over a 6-hour window, but tripping the limit locks
  # the IP out for a full 12 hours. Only failed logins count; see #create.
  def login_limiter
    RateLimiter.new("login:#{request.remote_ip}", limit: 15, period: 6.hours, lockout: 12.hours)
  end

  # Per-account counter, so guessing spread across many IPs is still bounded.
  # Keyed on the normalized name so nonexistent accounts are limited too without
  # revealing which names exist. Names no user can have skip it; the IP limiter
  # still counts those.
  def account_limiter_for(name)
    normalized = User.normalize_name(name)
    return nil if normalized.blank? || normalized.length > 20
    RateLimiter.new("login:account:#{normalized}", limit: 20, period: 1.hour)
  end

  # An IP the account has logged in from before bypasses the account limiter,
  # so a stranger cannot lock the real owner out of their usual location.
  def known_ip?(name)
    user = User.find_by_name(name) # rubocop:disable Rails/DynamicFindBy
    ip = UserIpTracker.normalize(request.remote_ip)
    return false if user.nil? || ip.nil?
    user.last_ip_addr.to_s == ip.to_s || UserIpAddress.where(user_id: user.id, ip_addr: ip.to_s).exists?
  end

  # Renders the rejection and returns true, unless Turnstile is on and the
  # attempt carries a solved token. The login overlay cannot host the widget
  # (its injected scripts are not nonced), so JSON callers get a url to the
  # full page instead.
  def reject_throttled_account?(url)
    if Danbooru.config.enable_turnstile?
      return false if TurnstileVerifier.verify(params["cf-turnstile-response"], request.remote_ip)

      DanbooruLogger.add_attributes("user.login" => "captcha_required")
      message = "Too many failed login attempts for this account. Please complete the captcha and try again."
      captcha_url = new_session_path({ url: local_redirect_path(url), captcha: 1 }.compact)
      respond_to do |fmt|
        fmt.html { redirect_to(captcha_url, notice: message) }
        fmt.json { render(json: { error: message, code: "captcha_required", url: captcha_url }, status: 429) }
      end
    else
      DanbooruLogger.add_attributes("user.login" => "account_rate_limited")
      message = "Too many failed login attempts for this account. Try again later."
      respond_to do |fmt|
        fmt.html { redirect_to(new_session_path, notice: message) }
        fmt.json { render(json: { error: message }, status: 429) }
      end
    end
    true
  end

  def session_creator
    SessionCreator.new(request, session, cookies, nil, nil)
  end

  def oauth_client_origin(url)
    return unless Danbooru.config.enable_oauth_provider?

    path = local_redirect_path(url)
    return unless path

    uri = URI.parse(path)
    return unless uri.path == "/oauth/authorize"

    query = Rack::Utils.parse_query(uri.query)
    redirect_uri = query["redirect_uri"].to_s
    app = Doorkeeper::Application.find_by(uid: query["client_id"].to_s)
    return unless app && Doorkeeper::OAuth::Helpers::URIChecker.valid_for_authorization?(redirect_uri, app.redirect_uri)

    DoorkeeperAuthorizationCsp.redirect_origin(redirect_uri)
  rescue URI::InvalidURIError
    nil
  end

  # url_from checks only the host, so it lets `javascript://<host>/...` through.
  def local_redirect_path(url)
    url = url_from(url)
    url if url.is_a?(String) && url.match?(%r{\A/(?![/\\])})
  end
end
