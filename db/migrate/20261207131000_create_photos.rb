class CreatePhotos < ActiveRecord::Migration[8.1]
  def change
    create_table :photos do |t|
      t.references :record, null: false, foreign_key: true, index: { unique: true }
      t.text :storage_key, null: false
      t.timestamptz :created_at, :updated_at, null: false
      t.index :storage_key, unique: true
    end
  end
end
