class PasswordResetsController < ApplicationController
  around_action { |_controller, action| I18n.with_locale(:ja, &action) }
  before_action :protect_account_link
  rate_limit to: 5, within: 5.minutes, only: :create, with: -> { request_notice }

  def new; end

  def create
    delivery = User.password_reset_delivery(params[:email])
    AccountMailer.password_reset(*delivery).deliver_later if delivery
    request_notice
  end

  def edit
    @token = params[:token]
    invalid_link unless AuthToken.locate(:password_reset, @token)
  end

  def update
    @token = params[:token]
    link = AuthToken.locate(:password_reset, @token)
    if link&.consume { |user| update_password?(user) }
      redirect_to new_session_path, notice: "パスワードを再設定しました。新しいパスワードでログインしてください。", status: :see_other
    elsif @user
      render :edit, status: :unprocessable_content
    else
      invalid_link
    end
  end

  private

  def update_password?(user)
    @user = user
    credentials = params.permit(:password, :password_confirmation)
    user.errors.add(:password, :blank) if credentials[:password].blank?
    user.errors.add(:password_confirmation, :blank) if credentials[:password_confirmation].blank?
    return false if user.errors.any? || !user.update(credentials)

    user.login_sessions.delete_all
    true
  end

  def invalid_link
    redirect_to new_password_reset_path, alert: "再設定リンクは無効か期限切れです。もう一度申請してください。", status: :see_other
  end

  def request_notice
    redirect_to new_session_path, notice: "入力したメールアドレスで登録がある場合、再設定のご案内を送信します。", status: :see_other
  end
end
