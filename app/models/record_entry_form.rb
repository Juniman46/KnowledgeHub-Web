class RecordEntryForm
  include ActiveModel::Model

  SUBMISSION_KEY_FORMAT = /\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/i

  attr_accessor :body, :submission_key

  def save(record, membership)
    membership.with_lock do
      record.lock!
      save_locked(record, membership)
    end
  end

  def key_for_form
    errors.include?(:submission_key) ? SecureRandom.uuid : submission_key
  end

  private

  def save_locked(record, membership)
    raise ActiveRecord::RecordNotFound unless accepts_entry?(record, membership)
    return false unless valid?

    RecordEntry.publish!(record: record, membership: membership, kind: self.class::KIND,
                         body: body, submission_key: submission_key)
  end
end
