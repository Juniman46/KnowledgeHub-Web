module ConsultationCompletion
  def open_consultation_by?(membership)
    status == "open" && ConsultationAccess.completion_actor?(self, membership)
  end

  def progress_editable_by?(membership)
    status == "open" && ConsultationAccess.owner?(self, membership)
  end

  def complete_consultation!(membership:, body:, additional_category_ids: nil, reply_review: nil, proposal: nil)
    membership.with_lock do
      lock!
      marker = OutcomeReplyReview.read(self, membership, reply_review)
      next lost_completion_rights(membership, marker) unless ConsultationAccess.completion_actor?(self, membership)

      body = proposal.body if proposal
      selection = AdditionalCategorySelection.new(additional_category_ids || self.additional_category_ids,
                                                  primary_id: primary_record_category&.category_id, team_id: team_id)
      complete_outcome(membership, body, selection, marker, proposal)
    end
  end

  private

  def complete_outcome(membership, body, selection, marker, proposal)
    return :invalid_categories unless selection.valid?
    return replay_outcome(membership, body, selection, proposal) if completed?
    raise ActiveRecord::RecordNotFound unless status == "open"
    return :blank unless body.is_a?(String) && body.present?

    return :new_replies unless OutcomeReplyReview.current?(self, marker)

    publish_outcome(membership, body, selection, proposal)
  end

  def lost_completion_rights(membership, marker)
    return :changed_actor if marker && status == "open" && ConsultationAccess.active_member?(self, membership)

    raise ActiveRecord::RecordNotFound
  end

  def publish_outcome(membership, body, selection, proposal)
    entry = confirmed_outcome(membership, body)
    return :conflict unless entry

    proposal&.capture!(entry)
    self.additional_categories = selection.categories
    update!(status: "completed")
    mark_trial_completed(membership, entry.published_at)
    :completed
  end

  def mark_trial_completed(membership, published_at)
    team = membership.team
    return unless team.trial_owner_id == membership.user_id && !team.trial_completed_at?

    Team.where(id: team_id, trial_owner_id: membership.user_id, trial_completed_at: nil)
        .update_all(trial_completed_at: published_at)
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
