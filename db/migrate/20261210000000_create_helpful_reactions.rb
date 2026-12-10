class CreateHelpfulReactions < ActiveRecord::Migration[8.1]
  def change
    create_table :helpful_reactions do |t|
      t.references :record_entry, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :membership, null: false, foreign_key: { on_delete: :cascade }
      t.timestamps
      t.index %i[record_entry_id membership_id], unique: true
    end
  end
end
