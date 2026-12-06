class AddSubmissionKeyToRecords < ActiveRecord::Migration[8.1]
  def change
    add_column :records, :submission_key, :string
    add_index :records, :submission_key, unique: true
  end
end
