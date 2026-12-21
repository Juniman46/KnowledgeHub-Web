class RecordEntry < ApplicationRecord
  include CorrectableEntry

  belongs_to :record
  belongs_to :author_membership, class_name: "Membership"
  has_many :entry_versions, foreign_key: :entry_id, inverse_of: :entry
  has_one :latest_version, -> { order(version_no: :desc) }, class_name: "EntryVersion", foreign_key: :entry_id
  has_many :outcome_sources, -> { order(:position) }, foreign_key: :outcome_id, inverse_of: :outcome

  validates :author_name, :kind, :published_at, presence: true

  def ai_summary?
    kind == "outcome" && summary_evidence.present?
  end

  def shared_comment?
    kind == "addendum" && record.direct_share?
  end

  def author_signature
    author_membership.left_at? ? "#{author_name}（退会）" : author_name
  end

  def self.publish!(record:, membership:, kind:, body:, submission_key: nil)
    scope = record.record_entries.where(author_membership: membership, kind: kind)
    transaction do
      existing = scope.find_by(submission_key: submission_key) if submission_key
      next existing if existing

      entry = scope.create!(author_name: membership.user.display_name, published_at: Time.current,
                            submission_key: submission_key)
      entry.entry_versions.create!(version_no: 1, body: body, editor_membership: membership)
      record.touch
      entry
    end
  end
end
