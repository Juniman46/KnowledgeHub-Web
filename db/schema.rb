# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_06_070000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "auth_tokens", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.text "purpose", null: false
    t.text "token_digest", null: false
    t.timestamptz "expires_at", null: false
    t.timestamptz "used_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["token_digest"], name: "index_auth_tokens_on_token_digest", unique: true
    t.index ["user_id"], name: "index_auth_tokens_on_user_id"
    t.check_constraint "purpose = ANY (ARRAY['email_confirmation'::text, 'password_reset'::text])", name: "auth_tokens_valid_purpose"
  end

  create_table "login_sessions", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_login_sessions_on_user_id"
  end

  create_table "memberships", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "team_id", null: false
    t.text "role", null: false
    t.timestamptz "joined_at", null: false
    t.timestamptz "left_at"
    t.timestamptz "welcome_seen_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["team_id"], name: "index_memberships_on_team_id"
    t.index ["user_id", "team_id"], name: "index_memberships_on_active_user_and_team", unique: true, where: "(left_at IS NULL)"
    t.index ["user_id"], name: "index_memberships_on_user_id"
    t.check_constraint "left_at IS NULL OR left_at >= joined_at", name: "memberships_valid_period"
    t.check_constraint "role = ANY (ARRAY['member'::text, 'representative'::text])", name: "memberships_valid_role"
  end

  create_table "records", force: :cascade do |t|
    t.bigint "team_id", null: false
    t.bigint "opened_by_membership_id", null: false
    t.text "title", null: false
    t.text "origin", null: false
    t.text "status", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["opened_by_membership_id"], name: "index_records_on_opened_by_membership_id"
    t.index ["team_id"], name: "index_records_on_team_id"
  end

  create_table "teams", force: :cascade do |t|
    t.text "name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  create_table "users", force: :cascade do |t|
    t.text "display_name", null: false
    t.text "email", null: false
    t.text "password_digest", null: false
    t.timestamptz "email_verified_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email"], name: "index_users_on_email", unique: true
  end

  add_foreign_key "auth_tokens", "users", on_delete: :cascade
  add_foreign_key "login_sessions", "users", on_delete: :cascade
  add_foreign_key "memberships", "teams"
  add_foreign_key "memberships", "users"
  add_foreign_key "records", "memberships", column: "opened_by_membership_id"
  add_foreign_key "records", "teams"
end
