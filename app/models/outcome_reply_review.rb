class OutcomeReplyReview
  def self.issue(record, membership, entries)
    marker = ids(ReplyActivity.from_entries(entries))
    verifier.generate(marker, purpose: purpose(record, membership))
  end

  def self.read(record, membership, token)
    return unless token.is_a?(String)

    verifier.verified(token, purpose: purpose(record, membership))
  end

  def self.current?(record, marker)
    ids(ReplyActivity.for_scope(record.replies)) == (marker || [ 0, 0 ])
  end

  def self.ids(activity)
    activity.values_at(:latest_reply_id, :latest_reply_version_id)
  end

  def self.verifier
    Rails.application.message_verifier(:outcome_reply_review)
  end

  def self.purpose(record, membership)
    "record/#{record.id}/membership/#{membership.id}"
  end

  private_class_method :ids, :verifier, :purpose
end
