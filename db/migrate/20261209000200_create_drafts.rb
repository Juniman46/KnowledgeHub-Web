class CreateDrafts < ActiveRecord::Migration[8.1]
  def change
    create_table :drafts do |t|
      t.references :record, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :owner_membership, null: false, foreign_key: { to_table: :memberships, on_delete: :cascade }
      t.text :purpose, :body, null: false
      t.integer :lock_version, null: false, default: 0
      t.timestamps
      t.index %i[record_id owner_membership_id purpose], unique: true
    end
  end
end
