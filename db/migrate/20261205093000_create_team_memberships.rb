class CreateTeamMemberships < ActiveRecord::Migration[8.1]
  def change
    create_table :teams do |t|
      t.text :name, null: false
      t.timestamps
    end

    create_memberships
    add_index :memberships, %i[user_id team_id], unique: true, where: "left_at IS NULL",
                                                 name: "index_memberships_on_active_user_and_team"
    add_check_constraint :memberships, "role IN ('member', 'representative')", name: "memberships_valid_role"
    add_check_constraint :memberships, "left_at IS NULL OR left_at >= joined_at", name: "memberships_valid_period"
  end

  private

  def create_memberships
    create_table :memberships do |t|
      t.references :user, null: false, foreign_key: true
      t.references :team, null: false, foreign_key: true
      t.text :role, null: false
      t.timestamptz :joined_at, null: false
      t.timestamptz :left_at
      t.timestamptz :welcome_seen_at
      t.timestamps
    end
  end
end
