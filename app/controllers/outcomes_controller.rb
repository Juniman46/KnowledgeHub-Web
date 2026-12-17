class OutcomesController < TeamAccessController
  include PolishingReview
  include OutcomeRecovery

  before_action :require_welcome_seen, :load_record
  before_action :read_input, only: %i[preview resolve create]
  before_action :prepare_selection, only: %i[preview resolve]
  rescue_from OutcomeSource::InvalidSelection, with: :invalid_sources
  rescue_from TextPolisher::Error, OutcomeProposal::Incomplete do |error|
    render_preview_error(error.message)
  end

  def new
    return head :not_found unless @record.open_consultation_by?(@membership)

    @additional_category_ids = @record.additional_category_ids
    load_review(refresh_marker: true)
  end

  def preview
    if @fields[:use_sources] == "1"
      @proposal = OutcomeProposal.originals(@record, @membership, @versions)
      return present_proposal
    end

    @review = TextPolisher.review(texts: @versions.map(&:body), membership: @membership, consultation: @record)
    return head :not_found unless refresh_completion?

    @versions = ApplicationRecord.uncached { OutcomeProposal.selected_versions(@record, @selected_ids) }
    return render_questions if @review.questions.any?

    present_polished(@review.texts)
  end

  def resolve
    texts = resolved_texts
    present_polished(texts) if texts
  end

  def create
    @proposal = OutcomeProposal.restore(@record, @membership, @fields) if @fields[:adopt] == "1"
    result = complete_outcome
    return redirect_to_record if %i[completed already_completed].include?(result)

    render_error(result)
  end

  private

  def prepare_selection
    return head :not_found unless @record.open_consultation_by?(@membership)

    @proposal = OutcomeProposal.restore(@record, @membership, @fields) if @fields[:preview_token].present?
    @versions = OutcomeProposal.selected_versions(@record, @selected_ids)
  end

  def refresh_completion?
    completion = ConsultationAccess.current_completion(@record, @membership)
    @record, @membership = completion if completion
    completion.present?
  end

  def review_context
    [ "consultation", @membership.id, @record.id, @versions.map(&:id) ]
  end

  def review_speakers
    labels = OutcomeSignatures.for_versions(@versions)
    @versions.map { |version| labels.speaker(version) }
  end

  def present_polished(texts)
    fields = { proposed_texts: texts, result_text: @fields[:result_text] }
    order = @review.display_order(@versions)
    @proposal = OutcomeProposal.polished(@record, @membership, @versions, fields, order: order)
    present_proposal
  end

  def present_proposal
    load_review
    render :new
  end

  def redirect_to_record
    redirect_to team_record_path(@team, @record, record_list_options),
                status: :see_other, notice: "対応結果を記録し、相談を完結しました。"
  end

  def load_record
    @record = @team.records.find(params[:record_id])
  end

  def outcome_fields
    fields = params[:outcome]
    return {} unless fields.is_a?(ActionController::Parameters)

    fields.permit(:body, :result_text, :reply_review, :use_sources, :originals, :preview_token, :adopt,
                  additional_category_ids: [], source_version_ids: [], proposed_texts: [])
  end

  def read_input
    @fields = outcome_fields
    @body = @fields[:body]
    @additional_category_ids = @fields[:additional_category_ids]
    @selected_ids = Array(@fields[:source_version_ids]).map(&:to_s)
    @reply_review = @fields[:reply_review]
  end

  def complete_outcome
    @proposal&.verify_selection!(@selected_ids)
    @record.complete_consultation!(membership: @membership, body: @body,
                                   additional_category_ids: @additional_category_ids,
                                   reply_review: @reply_review, proposal: @proposal)
  end

  def load_review(refresh_marker: false)
    @review_replies = @record.replies.preload(:latest_version, :author_membership).load
    @source_options = OutcomeSource.options(@record)
    @reply_review = OutcomeReplyReview.issue(@record, @membership, @review_replies) if refresh_marker
  end
end
