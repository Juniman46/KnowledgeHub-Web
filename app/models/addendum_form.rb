class AddendumForm < RecordEntryForm
  KIND = "addendum".freeze

  validate :check_body, :check_submission_key

  def save(record, membership)
    @comment = record.direct_share?
    entry = super
    return false unless entry
    return entry if entry.previously_new_record? || entry.entry_versions.find_by(version_no: 1)&.body == body

    errors.add(:submission_key, duplicate_message)
    false
  end

  private

  def check_body
    errors.add(:body, @comment ? "コメントの本文を入力してください。" : "追記の本文を入力してください。") if body.blank?
  end

  def check_submission_key
    return if SUBMISSION_KEY_FORMAT.match?(submission_key.to_s)

    action = @comment ? "コメントを投稿" : "追記"
    errors.add(:submission_key, "送信情報を更新しました。本文を確認して、もう一度#{action}してください。")
  end

  def duplicate_message
    return "このフォームでは別のコメントを投稿済みです。本文を確認して、もう一度投稿してください。" if @comment

    "このフォームでは別の内容を追記済みです。今回の本文を確認して、もう一度保存してください。"
  end

  def accepts_entry?(record, membership)
    record.accepts_addendum_from?(membership)
  end
end
