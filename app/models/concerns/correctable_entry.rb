module CorrectableEntry
  def public_correction_target?
    case kind
    when "original", "reply" then record.consultation?
    when "outcome", "addendum" then record.completed?
    else false
    end
  end

  def correctable_by?(member)
    !ai_summary? && public_correction_target? && author_membership_id == member.id && !member.left_at?
  end

  def published_version
    versions = entry_versions.where(correction_author_name: nil)
    kind == "original" ? versions.find_by(version_no: 1) : versions.order(version_no: :desc).first
  end

  def displayed_version
    latest = latest_version
    return latest unless kind == "original" && latest && latest.version_no > 1 && !latest.correction_author_name?

    published_version
  end

  def correct_body!(member:, body:, base_version:)
    member.with_lock do
      record.lock!
      reload
      raise ActiveRecord::RecordNotFound unless correctable_by?(member)

      save_correction(member, body, base_version)
    end
  end

  private

  def save_correction(member, body, base_version)
    return :blank unless body.is_a?(String) && body.present?

    return :unchanged if displayed_version&.body == body
    return :conflict unless base_version.to_s == latest_version.version_no.to_s

    append_correction(member, body)
    :corrected
  end

  def append_correction(member, body)
    entry_versions.create!(version_no: latest_version.version_no + 1, body: body, editor_membership: member,
                           correction_author_name: member.user.display_name)
    record.touch
  end
end
