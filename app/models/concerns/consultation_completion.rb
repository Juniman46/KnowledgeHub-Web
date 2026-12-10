module ConsultationCompletion
  def open_consultation_by?(membership)
    status == "open" && consultation_owner?(membership)
  end
  alias progress_editable_by? open_consultation_by?

  def complete_consultation!(membership:, body:, additional_category_ids: nil, seen_reply_id: nil)
    membership.with_lock do
      lock!
      raise ActiveRecord::RecordNotFound unless consultation_owner?(membership)

      selection = AdditionalCategorySelection.new(additional_category_ids || self.additional_category_ids,
                                                  primary_id: primary_record_category&.category_id)
      complete_outcome(membership, body, selection, seen_reply_id)
    end
  end

  private

  def consultation_owner?(membership)
    consultation? && opened_by_membership_id == membership.id && team_id == membership.team_id && !membership.left_at?
  end

  def complete_outcome(membership, body, selection, seen_reply_id)
    return :invalid_categories unless selection.valid?
    return replay_outcome(body, selection) if completed?
    raise ActiveRecord::RecordNotFound unless status == "open"
    return :blank unless body.is_a?(String) && body.present?

    return :new_replies unless replies_reviewed?(seen_reply_id)

    publish_outcome(membership, body, selection)
  end

  def replies_reviewed?(seen_reply_id)
    (seen_reply_id.presence || "0").to_s == (replies.maximum(:id) || 0).to_s
  end

  def publish_outcome(membership, body, selection)
    if outcome_entry
      return :conflict unless outcome_entry.author_membership_id == membership.id

      confirm_existing_outcome!(membership, body)
    else
      RecordEntry.publish!(record: self, membership: membership, kind: "outcome", body: body)
    end
    self.additional_categories = selection.categories
    update!(status: "completed")
    :completed
  end

  def confirm_existing_outcome!(membership, body)
    version = outcome_entry.latest_version
    unless version&.body == body
      outcome_entry.entry_versions.create!(version_no: version&.version_no.to_i + 1, body: body,
                                           editor_membership: membership)
    end
    outcome_entry.update!(published_at: Time.current, author_name: membership.user.display_name)
  end

  def replay_outcome(body, selection)
    version = outcome_entry&.latest_version
    version && version.body == body && selection.matches?(self) ? :already_completed : :conflict
  end
end
