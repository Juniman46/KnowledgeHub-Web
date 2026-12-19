module TrialConsultationFlow
  extend ActiveSupport::Concern

  included do
    helper_method :trial_practice?, :trial_unanswered_consultation?, :trial_written_outcome, :trial_return_record,
                  :trial_outcome_options, :own_completed_trial_practice?, :trial_practice_from_rings?,
                  :trial_rings_source_id, :trial_practice_discovered?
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
    version = trial_search_form_version(record)
    return unless version

    if params[:from_trial_result] == "1" && own_completed_trial_practice?(record)
      return start_trial_result_search(record)
    end

    return { q: search_keyword }.compact unless unchanged_trial_search?(record, version)

    { find_record: record.id, trial_result: ("1" if trial_result_context?(record)) }.compact
  end

  def start_trial_result_search(record)
    session[:trial_practice_searched_record_id] = record.id
    { find_record: record.id, trial_result: "1" }
  end

  def trial_search_form_version(record)
    version_id = params[:outcome_version_id]
    return unless version_id.is_a?(String) && version_id.match?(/\A[0-9]+\z/)

    trial_written_outcome(record)&.entry_versions&.find_by(id: version_id)
  end

  def unchanged_trial_search?(record, version)
    # Use the displayed version even if another tab has since corrected the outcome.
    return true if search_keyword == trial_keyword_for(record, version.body)

    params[:search_format] != "current" && accepted_legacy_trial_keyword?(record, version.body)
  end

  def accepted_legacy_trial_keyword?(record, body)
    return true if search_keyword == legacy_trial_keyword(body)

    record.trial_sample_id == TrialSamples.practice(:id) && body == TrialSamples.practice(:example_answer) &&
      search_keyword == TrialSamples.practice(:sample_search)
  end

  def trial_keyword_for(record, body)
    return if body.blank?

    record.trial_sample_id == TrialSamples.practice(:id) ? "エレファント" : legacy_trial_keyword(body)
  end

  def legacy_trial_keyword(body)
    return if body.blank?
    return TrialSamples.practice(:sample_search) if body == TrialSamples.practice(:legacy_example_answer)

    text = body.split(/[、。！？!?\r\n]+/).filter_map { |part| cleaned_search_keyword(part) }.first || body
    cleaned_search_keyword(text.grapheme_clusters.first(12).join)
  end

  def trial_return_record
    return @trial_return_record if defined?(@trial_return_record)

    source = trial_owned_consultation(params[:trial_return]) if trial_practice?
    @trial_return_record = source unless source&.studio_sample?
  end

  def own_completed_trial_practice?(record)
    record&.completed? && record.trial_sample_id == "elephant" && trial_written_outcome(record).present?
  end

  def tutorial_result_in_list?(records, search_record)
    own_completed_trial_practice?(search_record) && trial_result_context?(search_record) &&
      records.any? { |record| record.id == search_record.id }
  end

  def trial_practice_discovered?(record)
    own_completed_trial_practice?(record) && trial_practice_discoveries.include?(record.id.to_s)
  end

  def trial_practice_from_rings?(record)
    own_completed_trial_practice?(record) &&
      (session[:trial_practice_rings_record_id] == record.id || trial_rings_source_id(record).present?)
  end

  def trial_rings_source_id(record = @record)
    return unless record&.trial_sample_id == "elephant" && params[:trial_rings].present?

    rings = @team.trial_sample("rings")
    rings.id if rings && params[:trial_rings] == rings.id.to_s
  end

  def trial_completion_notice(result)
    return "対応結果を記録し、相談を完結しました。" unless trial_practice? && ConsultationAccess.owner?(@record, @membership)

    remember_trial_practice_completion if result == :completed
    nil
  end

  def remember_trial_practice_completion
    flash[:trial_practice_completed] = @record.id
    remember_trial_rings_source
  end

  def remember_trial_rings_source
    if trial_rings_source_id
      session[:trial_practice_rings_record_id] = @record.id
    else
      session.delete(:trial_practice_rings_record_id)
    end
  end

  def trial_outcome_options
    record_list_options.merge(trial_return: trial_return_record&.id, trial_rings: trial_rings_source_id).compact
  end
end
