class AddPersonalTrialToTeams < ActiveRecord::Migration[8.1]
  def change
    add_reference :teams, :trial_owner, foreign_key: { to_table: :users }, index: { unique: true }
    add_column :teams, :trial_completed_at, :datetime
  end
end
