class AccountMailer < ApplicationMailer
  self.delivery_job = AccountMailDeliveryJob
  default from: ENV.fetch("MAILER_FROM", "noreply@example.test")

  def email_confirmation(email, token)
    @confirmation_url = email_confirmation_url(token:)
    mail(to: email, subject: "ナレハブのメールアドレスを確認してください")
  end

  def password_reset(email, token)
    @reset_url = edit_password_reset_url(token:)
    mail(to: email, subject: "ナレハブのパスワード再設定")
  end
end
