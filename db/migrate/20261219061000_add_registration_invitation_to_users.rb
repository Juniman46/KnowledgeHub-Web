class AddRegistrationInvitationToUsers < ActiveRecord::Migration[8.1]
  def change
    add_reference :users, :registration_invitation,
                  foreign_key: { to_table: :team_invitations, on_delete: :nullify }
  end
end
