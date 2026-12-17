class AddSummaryEvidenceToRecordEntries < ActiveRecord::Migration[8.1]
  def change
    add_column :record_entries, :summary_evidence, :jsonb
  end
end
