class EmailConfirmationsController < ApplicationController
  before_action :protect_account_link

  def show
    link = AuthToken.locate(:email_confirmation, params[:token])
    confirmed = link&.consume do |user|
      !user.email_verified_at? && user.update!(email_verified_at: Time.current)
    end
    return invalid_link unless confirmed

    confirmation_complete(link.user_id)
  end

  private

  def confirmation_complete(user_id)
    session.delete(:pending_registration_id) if session[:pending_registration_id] == user_id
    redirect_to new_session_path, notice: "メールアドレスを確認しました。ログインしてください。", status: :see_other
  end

  def invalid_link
    alert = "確認リンクは無効か期限切れです。新規登録時の画面から確認メールを再送してください。"
    redirect_to new_session_path, alert:, status: :see_other
  end
end
