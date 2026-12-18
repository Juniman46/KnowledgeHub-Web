class LoginSession < ApplicationRecord
  belongs_to :user

  # Transfer the registration hint once. Only the invitation confirmation page can join the team.
  def self.start!(user)
    return [ create!(user:), nil ] unless user.registration_invitation_id

    user.with_lock do
      invitation_id = user.registration_invitation_id
      user.update!(registration_invitation: nil) if invitation_id
      [ create!(user:), invitation_id ]
    end
  end
end
