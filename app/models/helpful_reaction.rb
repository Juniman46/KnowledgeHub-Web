class HelpfulReaction < ApplicationRecord
  TARGET_KINDS = %w[outcome addendum].freeze

  belongs_to :record_entry
  belongs_to :membership

  validate :eligible_entry, :eligible_membership

  private

  def eligible_entry
    return unless record_entry
    return if TARGET_KINDS.include?(record_entry.kind) && record_entry.record&.completed?

    errors.add(:record_entry, "は完結した記録の対応結果か追記を指定してください。")
  end

  def eligible_membership
    return unless record_entry&.record && membership
    return if membership.team_id == record_entry.record.team_id && !membership.left_at?

    errors.add(:membership, "は記録のチームに所属している必要があります。")
  end
end
