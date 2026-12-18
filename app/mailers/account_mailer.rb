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

  def personal_invitation(invitation)
    @team = notice_label(invitation.team.name)
    @representative = notice_label(invitation.issuer.user.display_name)
    mail(to: invitation.recipient.email, subject: "ナレハブでチームへの招待が届きました")
  end

  private

  # Keep untrusted names out of headers and prevent links or extra lines in the notice.
  def notice_label(name)
    return "（ナレハブでご確認ください）" if name.match?(%r{[\p{Cc}\p{Cf}:/@]|\S[.。．｡]\S})

    name.squish.truncate(60, omission: "…")
  end
end
