class CreateRecordCategories < ActiveRecord::Migration[8.1]
  def change
    create_table :categories do |t|
      t.text :name, null: false
      t.timestamps
      t.index :name, unique: true
    end
    create_record_categories
  end

  private

  def create_record_categories
    create_table :record_categories do |t|
      t.references :record, null: false, foreign_key: true, index: false
      t.references :category, null: false, foreign_key: true
      t.boolean :is_primary, null: false, default: false
      t.timestamps
      t.index %i[record_id category_id], unique: true
      t.index :record_id, unique: true, where: "is_primary", name: "index_record_categories_on_primary_record"
    end
  end
end
