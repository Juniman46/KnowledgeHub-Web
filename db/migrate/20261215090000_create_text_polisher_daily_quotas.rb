class CreateTextPolisherDailyQuotas < ActiveRecord::Migration[8.1]
  def change
    create_table :text_polisher_daily_quotas, primary_key: %i[quota_date scope subject_id] do |t|
      t.date :quota_date, null: false
      t.string :scope, null: false
      t.bigint :subject_id, null: false
      t.integer :attempts, default: 0, null: false

      t.check_constraint "attempts >= 0", name: "text_polisher_daily_quotas_nonnegative"
      t.check_constraint "(scope = 'app' AND subject_id = 0) OR (scope = 'user' AND subject_id > 0)",
                         name: "text_polisher_daily_quotas_valid_subject"
    end
  end
end
