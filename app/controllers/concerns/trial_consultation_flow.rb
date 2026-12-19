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

  def submitted_trial_search_options
    record = trial_owned_consultation(params[:find_record], status: "completed")
    outcome = trial_written_outcome(record)
    version = outcome&.entry_versions&.find_by(id: params[:outcome_version_id])
    return unless version

    # Compare against the version actually shown in the form, even if the outcome was edited later.
    keyword = search_keyword
    keyword == trial_keyword_from(version.body) ? { find_record: record.id } : { q: keyword }.compact
  end

  def trial_keyword_from(body)
    return if body.blank?
    return TrialSamples.practice(:sample_search) if body == TrialSamples.practice(:example_answer)

    text = body.split(/[、。！？!?\r\n]+/).filter_map { |part| cleaned_search_keyword(part) }.first || body
    cleaned_search_keyword(text.grapheme_clusters.first(12).join)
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
