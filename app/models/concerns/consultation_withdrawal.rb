module ConsultationWithdrawal
  def withdrawable_by?(membership)
    consultation? && status != "withdrawn" && opened_by_membership_id == membership.id &&
      team_id == membership.team_id && !membership.left_at?
  end

  def withdrawal_confirmation(membership)
    signed_id(purpose: withdrawal_purpose(membership))
  end

  def withdraw_consultation!(membership, confirmation:)
    removed_blob = nil
    membership.with_lock do
      lock!
      raise ActiveRecord::RecordNotFound unless withdrawable_by?(membership)
      next false unless Record.find_signed(confirmation.to_s, purpose: withdrawal_purpose(membership)) == self

      removed_blob = clear_consultation!
      :withdrawn
    end
  rescue StandardError => e
    retry_committed_purge!(removed_blob, e)
  end

  private

  def retry_committed_purge!(blob, error)
    raise error unless blob && Record.exists?(id: id, status: "withdrawn")

    # Storage deletion happens after the database commit. Retry the private file without undoing the withdrawal.
    Rails.error.report(error, handled: true, context: { record_id: id })
    Rails.error.handle { blob.delete }
    :withdrawn
  end

  def withdrawal_purpose(membership)
    draft = Draft.where(record: self, owner_membership: membership, purpose: "progress").pick(:id, :lock_version)
    [ "withdraw-consultation", membership.id, updated_at.utc.iso8601(6), *Array(draft) ].join("-")
  end

  def delete_private_drafts!
    Draft.where(record: self).delete_all
    ConsultationResolution.where(record: self).delete_all
  end

  def clear_consultation!
    removed_blob = photo&.image&.blob
    photo&.destroy!
    delete_private_drafts!
    EntryVersion.where(entry_id: record_entries.select(:id)).delete_all
    record_entries.delete_all(:delete_all)
    record_categories.delete_all(:delete_all)
    # Keep the original submission key so a repeated post cannot recreate this consultation.
    update!(title: "取り下げ済み", status: "withdrawn", quoted_record_id: nil, consultation_supplement: nil)
    removed_blob
  end
end
