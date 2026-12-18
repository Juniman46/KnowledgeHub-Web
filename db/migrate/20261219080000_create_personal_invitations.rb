class CreatePersonalInvitations < ActiveRecord::Migration[8.1]
  def change
    create_codes
    create_table :personal_invitations do |t|
      t.references :team, null: false, foreign_key: true
      t.references :issuer, null: false, foreign_key: { to_table: :memberships }
      t.references :recipient, null: false, foreign_key: { to_table: :users }
      t.timestamptz :expires_at, null: false
      t.timestamptz :accepted_at, :declined_at, :revoked_at
      t.timestamps
      constrain_invitations(t)
    end
  end

  private

  def create_codes
    create_table :invitation_codes do |t|
      t.references :user, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.text :kind, null: false
      t.text :nonce, null: false
      t.text :token_digest, null: false, index: { unique: true }
      t.timestamptz :expires_at, null: false
      t.timestamps
      t.index %i[user_id kind], unique: true
      t.check_constraint "kind IN ('id', 'qr')", name: "invitation_codes_valid_kind"
    end
  end

  def constrain_invitations(table)
    table.index %i[team_id recipient_id], unique: true, name: "index_personal_invitations_pending",
                                          where: "accepted_at IS NULL AND declined_at IS NULL AND revoked_at IS NULL"
    table.check_constraint "(accepted_at IS NULL OR declined_at IS NULL) AND " \
                           "(accepted_at IS NULL OR revoked_at IS NULL) AND " \
                           "(declined_at IS NULL OR revoked_at IS NULL)", name: "personal_invitations_single_outcome"
  end
end
