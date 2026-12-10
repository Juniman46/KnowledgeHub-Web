module ConsultationCompletion
  def open_consultation_by?(membership)
    status == "open" && completion_actor?(membership)
  end

  def progress_editable_by?(membership)
    status == "open" && consultation_owner?(membership)
  end

  def complete_consultation!(membership:, body:, additional_category_ids: nil)
    membership.with_lock do
      lock!
      raise ActiveRecord::RecordNotFound unless completion_actor?(membership)

      selection = AdditionalCategorySelection.new(additional_category_ids || self.additional_category_ids,
                                                  primary_id: primary_record_category&.category_id)
      complete_outcome(membership, body, selection)
    end
  end

  private

  def active_consultation_member?(membership)
    consultation? && team_id == membership.team_id && !membership.left_at?
  end

  def consultation_owner?(membership)
    active_consultation_member?(membership) && opened_by_membership_id == membership.id
  end

  def completion_actor?(membership)
    return false unless active_consultation_member?(membership)
    return true if opened_by_membership_id == membership.id
    return false unless opened_by_membership.left_at?

    membership.role == "representative" || replies.last&.author_membership_id == membership.id
  end

  def complete_outcome(membership, body, selection)
    return :invalid_categories unless selection.valid?
    return replay_outcome(membership, body, selection) if completed?
    raise ActiveRecord::RecordNotFound unless status == "open"
    return :blank unless body.is_a?(String) && body.present?

    publish_outcome(membership, body, selection)
  end

  def publish_outcome(membership, body, selection)
    if outcome_entry
      return :conflict unless [ membership.id, opened_by_membership_id ].include?(outcome_entry.author_membership_id)

      confirm_existing_outcome!(membership, body)
    else
      RecordEntry.publish!(record: self, membership: membership, kind: "outcome", body: body)
    end
    self.additional_categories = selection.categories
    update!(status: "completed")
    :completed
  end

  def confirm_existing_outcome!(membership, body)
    entry = outcome_entry
    version = entry.latest_version
    unless version&.body == body && entry.author_membership_id == membership.id
      entry.entry_versions.create!(version_no: version&.version_no.to_i + 1, body: body, editor_membership: membership)
    end
    entry.update!(published_at: Time.current, author_membership: membership, author_name: membership.user.display_name)
  end

  def replay_outcome(membership, body, selection)
    return :conflict unless outcome_entry&.author_membership_id == membership.id

    version = outcome_entry.published_version
    version && version.body == body && selection.matches?(self) ? :already_completed : :conflict
  end
end
