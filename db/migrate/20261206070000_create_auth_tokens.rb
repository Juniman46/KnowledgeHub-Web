class CreateAuthTokens < ActiveRecord::Migration[8.1]
  def change
    create_table :auth_tokens do |t|
      t.references :user, null: false, foreign_key: { on_delete: :cascade }
      t.text :purpose, null: false
      t.text :token_digest, null: false, index: { unique: true }
      t.timestamptz :expires_at, null: false
      t.timestamptz :used_at
      t.timestamps
      t.check_constraint "purpose IN ('email_confirmation', 'password_reset')", name: "auth_tokens_valid_purpose"
    end
  end
end
