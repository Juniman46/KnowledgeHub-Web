class PersonalInvitationNotifier < ApplicationJob
  self.log_arguments = false

  def self.deliver(invitation)
    return false unless AccountMailer.perform_deliveries

    perform_later(invitation.id).present?
  rescue StandardError => e
    Rails.logger.warn("Personal invitation notice could not be queued (#{e.class})")
    false
  end

  def perform(invitation_id)
    invitation = PersonalInvitation.available.find_by(id: invitation_id)
    return unless invitation&.recipient&.email_verified_at?

    AccountMailer.personal_invitation(invitation).deliver_now
  rescue StandardError => e
    # A transport error may contain the recipient or message. The in-app invitation is independent.
    Rails.logger.warn("Personal invitation notice could not be delivered (#{e.class})")
  end
end
