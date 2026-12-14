class ConsultationAccess
  def self.active_member?(record, membership)
    record.consultation? && record.team_id == membership.team_id && !membership.left_at?
  end

  def self.owner?(record, membership)
    active_member?(record, membership) && record.opened_by_membership_id == membership.id
  end

  def self.completion_actor?(record, membership)
    return false unless active_member?(record, membership)
    return true if record.opened_by_membership_id == membership.id
    return false unless record.opened_by_membership.left_at?

    membership.role == "representative" || record.replies.last&.author_membership_id == membership.id
  end
end
