class DirectShareForm < RecordPostForm
  class SubmissionConflict < StandardError; end

  validates :submission_key, presence: true

  def save!(membership)
    membership.with_lock(requires_new: true) do
      raise ActiveRecord::RecordNotFound if membership.left_at?
      raise ActiveModel::ValidationError, self unless valid?

      existing = membership.team.records.find_by(submission_key: submission_key)
      next replay(existing, membership) if existing

      record = create_record_with_original!(membership, origin: "direct_share", status: "completed")
      RecordEntry.publish!(record: record, membership: membership, kind: "outcome", body: body)
      record
    end
  end

  private

  def replay(record, membership)
    raise ActiveRecord::RecordNotFound unless record.origin == "direct_share"
    raise ActiveRecord::RecordNotFound unless record.opened_by_membership_id == membership.id
    raise SubmissionConflict unless same_content?(record)

    record
  end

  def same_content?(record)
    record.title == title && record.primary_category == category &&
      record.original_entry.entry_versions.find_by(version_no: 1)&.body == body
  end
end
