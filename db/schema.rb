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

ActiveRecord::Schema[8.1].define(version: 2026_12_21_050000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "active_storage_attachments", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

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

  create_table "categories", force: :cascade do |t|
    t.text "name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "team_id"
    t.index ["name"], name: "index_categories_on_name", unique: true, where: "(team_id IS NULL)"
    t.index ["team_id", "name"], name: "index_categories_on_team_id_and_name", unique: true
  end

  create_table "consultation_resolutions", force: :cascade do |t|
    t.bigint "record_id", null: false
    t.bigint "owner_membership_id", null: false
    t.string "submission_key", null: false
    t.jsonb "draft_payload", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["owner_membership_id"], name: "index_consultation_resolutions_on_owner_membership_id"
    t.index ["record_id"], name: "index_consultation_resolutions_on_record_id"
    t.index ["submission_key"], name: "index_consultation_resolutions_on_submission_key", unique: true
  end

  create_table "drafts", force: :cascade do |t|
    t.bigint "record_id", null: false
    t.bigint "owner_membership_id", null: false
    t.text "purpose", null: false
    t.text "body", null: false
    t.integer "lock_version", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["owner_membership_id"], name: "index_drafts_on_owner_membership_id"
    t.index ["record_id", "owner_membership_id", "purpose"], name: "index_drafts_on_record_id_and_owner_membership_id_and_purpose", unique: true
  end

  create_table "entry_versions", force: :cascade do |t|
    t.bigint "entry_id", null: false
    t.integer "version_no", null: false
    t.text "body", null: false
    t.bigint "editor_membership_id", null: false
    t.text "edit_reason"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "correction_author_name"
    t.index ["editor_membership_id"], name: "index_entry_versions_on_editor_membership_id"
    t.index ["entry_id", "version_no"], name: "index_entry_versions_on_entry_id_and_version_no", unique: true
  end

  create_table "helpful_reactions", force: :cascade do |t|
    t.bigint "record_entry_id", null: false
    t.bigint "membership_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["membership_id"], name: "index_helpful_reactions_on_membership_id"
    t.index ["record_entry_id", "membership_id"], name: "index_helpful_reactions_on_record_entry_id_and_membership_id", unique: true
  end

  create_table "invitation_codes", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.text "kind", null: false
    t.text "nonce", null: false
    t.text "token_digest", null: false
    t.timestamptz "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["token_digest"], name: "index_invitation_codes_on_token_digest", unique: true
    t.index ["user_id", "kind"], name: "index_invitation_codes_on_user_id_and_kind", unique: true
    t.check_constraint "kind = ANY (ARRAY['id'::text, 'qr'::text])", name: "invitation_codes_valid_kind"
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

  create_table "outcome_sources", force: :cascade do |t|
    t.bigint "outcome_id", null: false
    t.bigint "source_version_id", null: false
    t.integer "position", null: false
    t.text "speaker_name", null: false
    t.text "adopted_text"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["outcome_id", "position"], name: "index_outcome_sources_on_outcome_id_and_position", unique: true
    t.index ["outcome_id", "source_version_id"], name: "index_outcome_sources_on_outcome_id_and_source_version_id", unique: true
    t.index ["source_version_id"], name: "index_outcome_sources_on_source_version_id"
  end

  create_table "personal_invitations", force: :cascade do |t|
    t.bigint "team_id", null: false
    t.bigint "issuer_id", null: false
    t.bigint "recipient_id", null: false
    t.timestamptz "expires_at", null: false
    t.timestamptz "accepted_at"
    t.timestamptz "declined_at"
    t.timestamptz "revoked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["issuer_id"], name: "index_personal_invitations_on_issuer_id"
    t.index ["recipient_id"], name: "index_personal_invitations_on_recipient_id"
    t.index ["team_id"], name: "index_personal_invitations_on_team_id"
    t.index ["team_id", "recipient_id"], name: "index_personal_invitations_pending", unique: true, where: "((accepted_at IS NULL) AND (declined_at IS NULL) AND (revoked_at IS NULL))"
    t.check_constraint "(accepted_at IS NULL OR declined_at IS NULL) AND (accepted_at IS NULL OR revoked_at IS NULL) AND (declined_at IS NULL OR revoked_at IS NULL)", name: "personal_invitations_single_outcome"
  end

  create_table "photos", force: :cascade do |t|
    t.bigint "record_id", null: false
    t.text "storage_key", null: false
    t.timestamptz "created_at", null: false
    t.timestamptz "updated_at", null: false
    t.index ["record_id"], name: "index_photos_on_record_id", unique: true
    t.index ["storage_key"], name: "index_photos_on_storage_key", unique: true
  end

  create_table "record_categories", force: :cascade do |t|
    t.bigint "record_id", null: false
    t.bigint "category_id", null: false
    t.boolean "is_primary", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["category_id"], name: "index_record_categories_on_category_id"
    t.index ["record_id", "category_id"], name: "index_record_categories_on_record_id_and_category_id", unique: true
    t.index ["record_id"], name: "index_record_categories_on_primary_record", unique: true, where: "is_primary"
  end

  create_table "record_entries", force: :cascade do |t|
    t.bigint "record_id", null: false
    t.bigint "author_membership_id", null: false
    t.text "author_name", null: false
    t.text "kind", null: false
    t.timestamptz "published_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "submission_key"
    t.jsonb "summary_evidence"
    t.index ["author_membership_id"], name: "index_record_entries_on_author_membership_id"
    t.index ["record_id", "author_membership_id", "kind", "submission_key"], name: "index_record_entries_on_submission", unique: true, where: "(submission_key IS NOT NULL)"
    t.index ["record_id", "kind"], name: "index_record_entries_on_singleton_kind", unique: true, where: "(kind = ANY (ARRAY['original'::text, 'outcome'::text]))"
    t.index ["record_id"], name: "index_record_entries_on_record_id"
  end

  create_table "records", force: :cascade do |t|
    t.bigint "team_id", null: false
    t.bigint "opened_by_membership_id", null: false
    t.text "title", null: false
    t.text "origin", null: false
    t.text "status", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "submission_key"
    t.bigint "quoted_record_id"
    t.text "consultation_supplement"
    t.bigint "consultation_thread_id"
    t.index ["consultation_thread_id"], name: "index_records_on_consultation_thread_id"
    t.index ["opened_by_membership_id"], name: "index_records_on_opened_by_membership_id"
    t.index ["quoted_record_id"], name: "index_records_on_quoted_record_id"
    t.index ["submission_key"], name: "index_records_on_submission_key", unique: true
    t.index ["team_id"], name: "index_records_on_team_id"
  end

  create_table "team_invitations", force: :cascade do |t|
    t.bigint "team_id", null: false
    t.bigint "issuer_id", null: false
    t.text "token_digest", null: false
    t.timestamptz "expires_at", null: false
    t.timestamptz "accepted_at"
    t.timestamptz "revoked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["issuer_id"], name: "index_team_invitations_on_issuer_id"
    t.index ["team_id"], name: "index_team_invitations_on_team_id"
    t.index ["token_digest"], name: "index_team_invitations_on_token_digest", unique: true
    t.check_constraint "accepted_at IS NULL OR revoked_at IS NULL", name: "team_invitations_single_outcome"
  end

  create_table "teams", force: :cascade do |t|
    t.text "name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "trial_owner_id"
    t.datetime "trial_completed_at"
    t.datetime "trial_terminology_explained_at"
    t.index ["trial_owner_id"], name: "index_teams_on_trial_owner_id", unique: true
  end

  create_table "text_polisher_daily_quotas", primary_key: ["quota_date", "scope", "subject_id"], force: :cascade do |t|
    t.date "quota_date", null: false
    t.string "scope", null: false
    t.bigint "subject_id", null: false
    t.integer "attempts", default: 0, null: false
    t.check_constraint "attempts >= 0", name: "text_polisher_daily_quotas_nonnegative"
    t.check_constraint "scope::text = 'app'::text AND subject_id = 0 OR scope::text = 'user'::text AND subject_id > 0", name: "text_polisher_daily_quotas_valid_subject"
  end

  create_table "users", force: :cascade do |t|
    t.text "display_name", null: false
    t.text "email", null: false
    t.text "password_digest", null: false
    t.timestamptz "email_verified_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "registration_invitation_id"
    t.index ["email"], name: "index_users_on_email", unique: true
    t.index ["registration_invitation_id"], name: "index_users_on_registration_invitation_id"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "auth_tokens", "users", on_delete: :cascade
  add_foreign_key "categories", "teams"
  add_foreign_key "consultation_resolutions", "memberships", column: "owner_membership_id", on_delete: :cascade
  add_foreign_key "consultation_resolutions", "records", on_delete: :cascade
  add_foreign_key "drafts", "memberships", column: "owner_membership_id", on_delete: :cascade
  add_foreign_key "drafts", "records", on_delete: :cascade
  add_foreign_key "entry_versions", "memberships", column: "editor_membership_id"
  add_foreign_key "entry_versions", "record_entries", column: "entry_id"
  add_foreign_key "helpful_reactions", "memberships", on_delete: :cascade
  add_foreign_key "helpful_reactions", "record_entries", on_delete: :cascade
  add_foreign_key "invitation_codes", "users", on_delete: :cascade
  add_foreign_key "login_sessions", "users", on_delete: :cascade
  add_foreign_key "memberships", "teams"
  add_foreign_key "memberships", "users"
  add_foreign_key "outcome_sources", "entry_versions", column: "source_version_id", on_delete: :cascade
  add_foreign_key "outcome_sources", "record_entries", column: "outcome_id", on_delete: :cascade
  add_foreign_key "personal_invitations", "memberships", column: "issuer_id"
  add_foreign_key "personal_invitations", "teams"
  add_foreign_key "personal_invitations", "users", column: "recipient_id"
  add_foreign_key "photos", "records"
  add_foreign_key "record_categories", "categories"
  add_foreign_key "record_categories", "records"
  add_foreign_key "record_entries", "memberships", column: "author_membership_id"
  add_foreign_key "record_entries", "records"
  add_foreign_key "records", "memberships", column: "opened_by_membership_id"
  add_foreign_key "records", "records", column: "consultation_thread_id", on_delete: :nullify
  add_foreign_key "records", "records", column: "quoted_record_id", on_delete: :nullify
  add_foreign_key "records", "teams"
  add_foreign_key "team_invitations", "memberships", column: "issuer_id"
  add_foreign_key "team_invitations", "teams"
  add_foreign_key "teams", "users", column: "trial_owner_id"
  add_foreign_key "users", "team_invitations", column: "registration_invitation_id", on_delete: :nullify
end
