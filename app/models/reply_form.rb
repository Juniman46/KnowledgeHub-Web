class ReplyForm < RecordEntryForm
  KIND = "reply".freeze

  validates :body, presence: { message: "返信の本文を入力してください。" }
  validates :submission_key, format: { with: SUBMISSION_KEY_FORMAT,
                                       message: "送信情報を更新しました。本文を確認して、もう一度返信してください。" }

  private

  def save_locked(record, membership)
    return super unless record.consultation? && record.completed? && record.accepts_addendum_from?(membership)
    raise ActiveRecord::RecordNotFound if membership.id == record.opened_by_membership_id

    return :closed unless valid?

    replayed_reply(record, membership) || :closed
  end

  def replayed_reply(record, membership)
    posted = record.replies.find_by(author_membership: membership, submission_key: submission_key)
    posted if posted && posted.entry_versions.find_by(version_no: 1)&.body == body
  end

  def accepts_entry?(record, membership)
    record.accepts_reply_from?(membership)
  end
end
