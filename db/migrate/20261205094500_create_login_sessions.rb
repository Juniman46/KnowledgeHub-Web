class CreateLoginSessions < ActiveRecord::Migration[8.1]
  def change
    create_table :login_sessions do |t|
      t.references :user, null: false, foreign_key: { on_delete: :cascade }
      t.timestamps
    end
  end
end
