class ReplyForm
  include ActiveModel::Model

  attr_accessor :body, :submission_key

  validates :body, presence: { message: "返信の本文を入力してください。" }
  validates :submission_key, format: { with: /\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/i,
                                       message: "送信情報を更新しました。本文を確認して、もう一度返信してください。" }

  def save(record, membership)
    membership.with_lock do
      record.with_lock do
        raise ActiveRecord::RecordNotFound unless record.accepts_reply_from?(membership)

        if valid?
          RecordEntry.publish!(record: record, membership: membership, kind: "reply",
                               body: body, submission_key: submission_key)
        else
          self.submission_key = SecureRandom.uuid if errors.include?(:submission_key)
          false
        end
      end
    end
  end
end
