class EmailConfirmationsController < ApplicationController
  before_action :protect_account_link

  def show
    link = AuthToken.locate(:email_confirmation, params[:token])
    confirmed = link&.consume do |user|
      !user.email_verified_at? && user.update!(email_verified_at: Time.current)
    end
    return confirmation_complete(link.user_id, "メールアドレスを確認しました。") if confirmed

    user_id = AuthToken.confirmed_email_user_id(params[:token])
    return invalid_link unless user_id

    confirmation_complete(user_id, "メールアドレスは確認済みです。")
  end

  private

  def confirmation_complete(user_id, message)
    session.delete(:pending_registration_id) if session[:pending_registration_id] == user_id
    return redirect_to new_session_path, notice: "#{message}ログインしてください。", status: :see_other unless current_user

    message += "現在は別のアカウントでログイン中です。登録したブラウザに戻るか、ログアウトしてログインし直してください。" if current_user.id != user_id
    redirect_to account_path, notice: message, status: :see_other
  end

  def invalid_link
    alert = "この確認リンクは使えません。最新の確認メールを開いてください。未確認のまま期限が切れた場合は、登録時の画面から再送してください。"
    redirect_to current_user ? account_path : new_session_path, alert:, status: :see_other
  end
end
