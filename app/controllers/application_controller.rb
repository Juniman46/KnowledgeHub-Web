class ApplicationController < ActionController::Base
  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern

  # Changes to the importmap will invalidate the etag for HTML responses
  stale_when_importmap_changes

  private

  def protect_account_link
    no_store
    response.set_header("Referrer-Policy", "no-referrer")
  end

  # Native POSTs need a non-null Origin for Rails' CSRF check. Only use this
  # on forms whose URL contains no secret. Never send a referrer off-site.
  def protect_invitation_form
    no_store
    response.set_header("Referrer-Policy", "same-origin")
  end

  def current_user
    return unless session[:login_session_id]

    @current_user ||= User.human.joins(:login_sessions).where.not(email_verified_at: nil)
                          .find_by(login_sessions: { id: session[:login_session_id] })
  end

  def prioritize_pending_team_invitation
    invitation_id = session[:pending_team_invitation_id]
    return unless invitation_id && TeamInvitation.available.exists?(id: invitation_id)

    redirect_to invitation_path, status: :see_other
  end

  def require_login
    redirect_to new_session_path unless current_user
  end
end
