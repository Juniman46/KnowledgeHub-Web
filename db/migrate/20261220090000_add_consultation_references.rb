class AddConsultationReferences < ActiveRecord::Migration[8.1]
  def change
    add_reference :records, :quoted_record, foreign_key: { to_table: :records, on_delete: :nullify }
    add_column :records, :consultation_supplement, :text

    create_table :consultation_resolutions do |t|
      t.references :record, null: false, foreign_key: { on_delete: :cascade }
      t.references :owner_membership, null: false, foreign_key: { to_table: :memberships, on_delete: :cascade }
      t.string :submission_key, null: false, index: { unique: true }
      t.jsonb :draft_payload, null: false
      t.timestamps
    end
  end
end
