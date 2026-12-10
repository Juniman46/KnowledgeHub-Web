module ConsultationCompletion
  def open_consultation_by?(membership)
    status == "open" && completion_actor?(membership)
  end

  def progress_editable_by?(membership)
    status == "open" && consultation_owner?(membership)
  end

  def complete_consultation!(membership:, body:, additional_category_ids: nil, reply_review: nil, proposal: nil)
    membership.with_lock do
      lock!
      marker = OutcomeReplyReview.read(self, membership, reply_review)
      next lost_completion_rights(membership, marker) unless completion_actor?(membership)

      selection = AdditionalCategorySelection.new(additional_category_ids || self.additional_category_ids,
                                                  primary_id: primary_record_category&.category_id)
      complete_outcome(membership, body, selection, marker, proposal)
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

  def complete_outcome(membership, body, selection, marker, proposal)
    return :invalid_categories unless selection.valid?
    return replay_outcome(membership, body, selection, proposal) if completed?
    raise ActiveRecord::RecordNotFound unless status == "open"
    return :blank unless body.is_a?(String) && body.present?

    return :new_replies unless OutcomeReplyReview.current?(self, marker)

    publish_outcome(membership, body, selection, proposal)
  end

  def lost_completion_rights(membership, marker)
    return :changed_actor if marker && status == "open" && active_consultation_member?(membership)

    raise ActiveRecord::RecordNotFound
  end

  def publish_outcome(membership, body, selection, proposal)
    entry = confirmed_outcome(membership, body)
    return :conflict unless entry

    proposal&.capture!(entry)
    self.additional_categories = selection.categories
    update!(status: "completed")
    :completed
  end

  def confirmed_outcome(membership, body)
    return RecordEntry.publish!(record: self, membership: membership, kind: "outcome", body: body) unless outcome_entry
    return unless [ membership.id, opened_by_membership_id ].include?(outcome_entry.author_membership_id)

    confirm_existing_outcome!(membership, body)
    outcome_entry
  end

  def confirm_existing_outcome!(membership, body)
    entry = outcome_entry
    version = entry.latest_version
    unless version&.body == body && entry.author_membership_id == membership.id
      entry.entry_versions.create!(version_no: version&.version_no.to_i + 1, body: body, editor_membership: membership)
    end
    entry.update!(published_at: Time.current, author_membership: membership, author_name: membership.user.display_name)
  end

  def replay_outcome(membership, body, selection, proposal)
    return :conflict unless outcome_entry&.author_membership_id == membership.id

    return :conflict unless outcome_sources_match?(proposal)

    version = outcome_entry.published_version
    version && version.body == body && selection.matches?(self) ? :already_completed : :conflict
  end

  def outcome_sources_match?(proposal)
    proposal ? proposal.matches?(outcome_entry) : !outcome_entry.outcome_sources.exists?
  end
end
