class AddTeamToCategories < ActiveRecord::Migration[8.1]
  def up
    add_reference :categories, :team, foreign_key: true, index: false
    remove_index :categories, :name
    add_index :categories, :name, unique: true, where: "team_id IS NULL"
    add_index :categories, %i[team_id name], unique: true
  end

  def down
    if select_value("SELECT 1 FROM categories WHERE team_id IS NOT NULL LIMIT 1")
      raise ActiveRecord::IrreversibleMigration, "チーム専用カテゴリが残っているため共通化できません"
    end

    remove_index :categories, %i[team_id name]
    remove_index :categories, :name
    remove_reference :categories, :team, foreign_key: true
    add_index :categories, :name, unique: true
  end
end
