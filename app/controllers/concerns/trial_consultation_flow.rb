module TrialConsultationFlow
  extend ActiveSupport::Concern

  included do
    helper_method :trial_practice?, :trial_unanswered_consultation?, :trial_written_outcome, :trial_return_record,
                  :trial_outcome_options
  end

  private

  def trial_practice?
    @record.trial_sample_id == "elephant"
  end

  def trial_unanswered_consultation?
    @team.trial? && @record.status == "open" && !@record.studio_sample? &&
      ConsultationAccess.owner?(@record, @membership) && (@replies || @review_replies || @record.replies).empty?
  end

  def trial_written_outcome(record)
    return unless @team.trial? && record&.completed? && ConsultationAccess.owner?(record, @membership)

    outcome = record.outcome_entry
    outcome if outcome&.author_membership_id == @membership.id
  end

  def trial_owned_consultation(id, status: %w[open completed])
    return unless @team.trial? && id.is_a?(String) && id.match?(/\A\d+\z/)

    @team.records.find_by(id: id, origin: "consultation", status: status, opened_by_membership_id: @membership.id)
  end

  def trial_return_record
    return @trial_return_record if defined?(@trial_return_record)

    source = trial_owned_consultation(params[:trial_return]) if trial_practice?
    @trial_return_record = source unless source&.studio_sample?
  end

  def trial_outcome_options
    options = record_list_options
    trial_return_record ? options.merge(trial_return: trial_return_record.id) : options
  end
end
