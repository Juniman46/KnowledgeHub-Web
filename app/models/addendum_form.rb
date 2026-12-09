class AddendumForm < RecordEntryForm
  KIND = "addendum".freeze

  validates :body, presence: { message: "追記の本文を入力してください。" }
  validates :submission_key, format: { with: SUBMISSION_KEY_FORMAT,
                                       message: "送信情報を更新しました。本文を確認して、もう一度追記してください。" }

  def save(record, membership)
    entry = super
    return false unless entry
    return entry if entry.previously_new_record? || entry.entry_versions.find_by(version_no: 1)&.body == body

    errors.add(:submission_key, "このフォームでは別の内容を追記済みです。今回の本文を確認して、もう一度保存してください。")
    false
  end

  private

  def accepts_entry?(record, membership)
    record.accepts_addendum_from?(membership)
  end
end
