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

  def self.current_completion(record, membership)
    return unless membership&.id

    ApplicationRecord.uncached do
      actor = Membership.active.find_by(id: membership.id, team_id: membership.team_id, user_id: membership.user_id)
      next unless actor

      current_record = Record.find_by(id: record.id, team_id: record.team_id)
      [ current_record, actor ] if current_record&.open_consultation_by?(actor)
    end
  rescue ActiveRecord::ActiveRecordError, PG::Error
    nil
  end
end
