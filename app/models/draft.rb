class Draft < ApplicationRecord
  belongs_to :record
  belongs_to :owner_membership, class_name: "Membership"

  validates :body, :purpose, presence: true

  def self.progress_for(record, membership)
    find_or_initialize_by(record: record, owner_membership: membership, purpose: "progress")
  end

  # After publishing, the new entry ID invalidates forms opened before the draft was cleared.
  def progress_revision
    persisted? ? "draft-#{id}-#{lock_version}" : record.progress_notes.maximum(:id).to_i.to_s
  end

  def write_progress!(body:, revision:, share:)
    raise ActiveRecord::StaleObjectError.new(self, "update") unless revision == progress_revision
    return update!(body: body) unless share

    RecordEntry.publish!(record: record, membership: owner_membership, kind: "progress", body: body)
    destroy! if persisted?
  end
end
