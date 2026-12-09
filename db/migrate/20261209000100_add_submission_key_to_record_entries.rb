class AddSubmissionKeyToRecordEntries < ActiveRecord::Migration[8.1]
  def change
    add_column :record_entries, :submission_key, :uuid
    add_index :record_entries, %i[record_id author_membership_id kind submission_key],
              unique: true, where: "submission_key IS NOT NULL", name: "index_record_entries_on_submission"
  end
end
