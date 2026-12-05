class CreateUsers < ActiveRecord::Migration[8.1]
  def change
    create_table :users do |t|
      t.text :display_name, null: false
      t.text :email, null: false
      t.text :password_digest, null: false
      t.timestamptz :email_verified_at
      t.timestamps
    end

    add_index :users, :email, unique: true
  end
end
