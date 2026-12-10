module ConsultationWithdrawal
  def withdrawable_by?(membership)
    consultation? && status != "withdrawn" && opened_by_membership_id == membership.id &&
      team_id == membership.team_id && !membership.left_at?
  end

  def withdrawal_confirmation(membership)
    signed_id(purpose: withdrawal_purpose(membership))
  end

  def withdraw_consultation!(membership, confirmation:)
    membership.with_lock do
      lock!
      raise ActiveRecord::RecordNotFound unless withdrawable_by?(membership)
      next false unless Record.find_signed(confirmation.to_s, purpose: withdrawal_purpose(membership)) == self

      clear_consultation!
    end
  end

  private

  def withdrawal_purpose(membership)
    "withdraw-consultation-#{membership.id}-#{updated_at.utc.iso8601(6)}"
  end

  def clear_consultation!
    photo&.destroy!
    Draft.where(record: self).delete_all
    EntryVersion.where(entry_id: record_entries.select(:id)).delete_all
    record_entries.delete_all(:delete_all)
    record_categories.delete_all(:delete_all)
    # Keep the original submission key so a repeated post cannot recreate this consultation.
    update!(title: "取り下げ済み", status: "withdrawn")
  end
end
