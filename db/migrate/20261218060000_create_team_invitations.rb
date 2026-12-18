class CreateTeamInvitations < ActiveRecord::Migration[8.1]
  def change
    create_table :team_invitations do |t|
      t.references :team, null: false, foreign_key: true
      t.references :issuer, null: false, foreign_key: { to_table: :memberships }
      t.text :token_digest, null: false, index: { unique: true }
      t.timestamptz :expires_at, null: false
      t.timestamptz :accepted_at
      t.timestamptz :revoked_at
      t.timestamps
      t.check_constraint "accepted_at IS NULL OR revoked_at IS NULL", name: "team_invitations_single_outcome"
    end
  end
end
