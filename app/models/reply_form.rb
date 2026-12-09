class ReplyForm < RecordEntryForm
  KIND = "reply".freeze

  validates :body, presence: { message: "返信の本文を入力してください。" }
  validates :submission_key, format: { with: SUBMISSION_KEY_FORMAT,
                                       message: "送信情報を更新しました。本文を確認して、もう一度返信してください。" }

  private

  def accepts_entry?(record, membership)
    record.accepts_reply_from?(membership)
  end
end
