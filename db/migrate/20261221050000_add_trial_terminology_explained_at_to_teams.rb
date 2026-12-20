class AddTrialTerminologyExplainedAtToTeams < ActiveRecord::Migration[8.1]
  def change
    add_column :teams, :trial_terminology_explained_at, :datetime
  end
end
