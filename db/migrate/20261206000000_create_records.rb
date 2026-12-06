class CreateRecords < ActiveRecord::Migration[8.1]
  def change
    create_table :records do |t|
      t.references :team, null: false, foreign_key: true
      t.references :opened_by_membership, null: false, foreign_key: { to_table: :memberships }
      t.text :title, :origin, :status, null: false
      t.timestamps
    end
  end
end
