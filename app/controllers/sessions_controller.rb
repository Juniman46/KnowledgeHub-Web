class SessionsController < ApplicationController
  before_action :no_store
  before_action :redirect_if_signed_in, only: %i[new create]
  rate_limit to: 10, within: 3.minutes, only: :create, with: lambda {
    flash.now[:alert] = "しばらく待ってから、もう一度ログインしてください。"
    render :new, status: :too_many_requests
  }

  def new; end

  def create
    credentials = params.permit(:email, :password)
    @email = credentials[:email].to_s
    user = authenticate_user(credentials[:password].to_s)

    if user&.email_verified_at? && !user.studio_sample?
      sign_in(user)
    else
      flash.now[:alert] = "ログインできませんでした。入力内容とメール認証の状況を確認してください。"
      render :new, status: :unprocessable_content
    end
  end

  def destroy
    LoginSession.where(id: session[:login_session_id]).delete_all
    reset_session
    redirect_to new_session_path, status: :see_other
  end

  private

  def authenticate_user(password)
    return if password.bytesize > ActiveModel::SecurePassword::MAX_PASSWORD_LENGTH_ALLOWED

    User.authenticate_by(email: @email, password: password)
  end

  def sign_in(user)
    login, registration_invitation_id = LoginSession.start!(user)
    invitation_id = login_invitation_id(registration_invitation_id)
    reset_session
    session[:login_session_id] = login.id
    session[:pending_team_invitation_id] = invitation_id if invitation_id
    redirect_to invitation_id ? invitation_path : account_path, status: :see_other
  end

  def login_invitation_id(registration_id)
    current_id = session[:pending_team_invitation_id]
    return registration_id unless current_id
    return current_id unless registration_id

    TeamInvitation.available.exists?(id: current_id) ? current_id : registration_id
  end

  def redirect_if_signed_in
    redirect_to account_path if current_user
  end
end
