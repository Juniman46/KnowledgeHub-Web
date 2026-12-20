class ConsultationResolution < ApplicationRecord
  class DraftConflict < StandardError; end

  belongs_to :record
  belongs_to :owner_membership, class_name: "Membership"

  validates :submission_key, presence: true
  validate :valid_draft, :available_source, if: :owner_membership

  def self.sources(member)
    raise ActiveRecord::RecordNotFound if member.left_at?

    member.team.records.where(origin: "consultation", status: "completed")
  end

  def self.history(member)
    where(owner_membership: member, record_id: sources(member).select(:id))
  end

  # Posting the draft and resolving it must take the same membership lock.
  def self.resolve!(member, source_id, key, draft)
    member.with_lock do
      source = sources(member).lock.find(source_id)
      raise ActiveRecord::RecordNotFound if Record.exists?(submission_key: key)

      existing = find_by(owner_membership: member, submission_key: key)
      next existing.verify_draft!(source, draft) if existing

      create!(record: source, owner_membership: member, submission_key: key, draft_payload: draft)
    end
  end

  def self.undo!(member, id)
    member.with_lock do
      resolution = history(member).find(id)
      resolution.record = sources(member).lock.find(resolution.record_id)
      resolution.destroy!
    end
  end

  def verify_draft!(source, draft)
    raise ActiveRecord::RecordNotFound if record_id != source.id
    raise DraftConflict unless draft_payload == draft.stringify_keys

    self
  end

  def original_body
    draft_payload["original_body"].presence || draft_payload.fetch("body")
  end

  def had_photo?
    ActiveModel::Type::Boolean.new.cast(draft_payload["had_photo"])
  end

  private

  def available_source
    return if record&.completed? && ConsultationAccess.active_member?(record, owner_membership)

    errors.add(:record, :invalid)
  end

  def valid_draft
    return errors.add(:draft_payload, :invalid) unless draft_payload.is_a?(Hash)

    errors.add(:draft_payload, :blank) if draft_payload["body"].blank?
    errors.add(:draft_payload, :invalid) unless available_category?(draft_payload["category_id"].to_s)
  end

  def available_category?(id)
    id.match?(/\A\d+\z/) && Category.visible_to(owner_membership.team_id).exists?(id: id)
  end
end
