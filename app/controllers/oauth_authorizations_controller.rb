# frozen_string_literal: true

class OauthAuthorizationsController < Doorkeeper::AuthorizationsController
  layout "default"

  before_action :reject_unconfigured_staff_only_scopes, only: %i[new create]

  def authenticate_resource_owner!
    if CurrentUser.api_key.present? || CurrentUser.oauth_token.present?
      render_expected_error(:forbidden, "This action requires browser authentication")
      return
    end
    super
  end

  private

  # Apps without configured scopes may request any server scope; staff-only ones must be listed explicitly.
  def reject_unconfigured_staff_only_scopes
    app = pre_auth.client&.application
    return if app.nil?
    missing = (pre_auth.scopes.to_a & DoorkeeperApplicationDecorator::STAFF_ONLY_SCOPES) - app.scopes.to_a
    return if missing.empty?
    app.authorization_denial_reason = "This application is not allowed to request the #{missing.join(', ')} scope."
    render_error
  end

  def render_error
    reason = pre_auth.client&.application&.authorization_denial_reason
    if reason
      error = Struct.new(:body).new({ error_description: reason })
      render(:error, locals: { error_response: error }, status: 403)
    else
      super
    end
  end
end
