class CreateRecordEntries < ActiveRecord::Migration[8.1]
  def change
    create_table :record_entries do |t|
      t.references :record, null: false, foreign_key: true
      t.references :author_membership, null: false, foreign_key: { to_table: :memberships }
      t.text :author_name, :kind, null: false
      t.timestamptz :published_at, null: false
      t.timestamps
      t.index %i[record_id kind], unique: true, where: "kind IN ('original', 'outcome')",
                                  name: "index_record_entries_on_singleton_kind"
    end
    create_entry_versions
  end

  private

  def create_entry_versions
    create_table :entry_versions do |t|
      t.references :entry, null: false, foreign_key: { to_table: :record_entries }, index: false
      t.integer :version_no, null: false
      t.text :body, null: false
      t.references :editor_membership, null: false, foreign_key: { to_table: :memberships }
      t.text :edit_reason
      t.timestamps
      t.index %i[entry_id version_no], unique: true
    end
  end
end
