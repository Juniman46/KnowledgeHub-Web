class CreateOutcomeSources < ActiveRecord::Migration[8.1]
  def change
    create_table :outcome_sources do |t|
      t.references :outcome, null: false, index: false, foreign_key: { to_table: :record_entries, on_delete: :cascade }
      t.references :source_version, null: false, foreign_key: { to_table: :entry_versions, on_delete: :cascade }
      t.integer :position, null: false
      t.text :speaker_name, null: false
      t.text :adopted_text
      t.timestamps
      t.index %i[outcome_id position], unique: true
      t.index %i[outcome_id source_version_id], unique: true
    end
  end
end
