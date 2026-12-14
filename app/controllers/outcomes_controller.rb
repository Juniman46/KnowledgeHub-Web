class OutcomesController < TeamAccessController
  before_action :require_welcome_seen, :load_record
  before_action :read_input, only: %i[preview create]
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
    return head :not_found unless @record.open_consultation_by?(@membership)

    @proposal = OutcomeProposal.restore(@record, @membership, @fields) if @fields[:preview_token].present?
    @proposal = OutcomeProposal.prepare(@record, @membership, @selected_ids, originals: @fields[:use_sources] == "1")
    load_review
    render :new
  end

  def create
    @proposal = OutcomeProposal.restore(@record, @membership, @fields) if @fields[:adopt] == "1"
    result = complete_outcome
    return redirect_to_record if %i[completed already_completed].include?(result)

    render_error(result)
  end

  ERRORS = {
    blank: [ "対応結果を入力してください。", :unprocessable_content ],
    invalid_categories: [ "追加カテゴリを選び直してください。", :unprocessable_content ],
    new_replies: [ "返信が追加・訂正されました。最新の内容を読んでから、対応結果を確定してください。", :conflict ],
    changed_actor: [ "完結できる担当者が変わりました。今回の入力は保存されていません。", :conflict ],
    conflict: [ "すでに別の内容で完結しています。今回の入力は保存されていません。", :conflict ]
  }.freeze
  private_constant :ERRORS

  private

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

    fields.permit(:body, :reply_review, :use_sources, :originals, :preview_token, :adopt,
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

  def invalid_sources
    keep_edited_copy
    # Source validation may have rolled back a completion transaction.
    @record.reload
    render_preview_error("選んだ発言が変更されたか、掲載案と選択が一致しません。使う文章を選び直してください。")
  end

  def render_preview_error(message)
    return head :not_found unless @record.open_consultation_by?(@membership)

    @preview_requested = true
    load_review
    recover_previous_proposal if @proposal
    flash.now[:alert] = message
    render :new, status: :unprocessable_content
  end

  def render_error(result)
    message, status = ERRORS.fetch(result)
    @conflict = %i[conflict changed_actor].include?(result) || @record.completed?
    @new_replies = result == :new_replies
    unless @conflict
      load_review(refresh_marker: @new_replies)
      keep_edited_copy if @new_replies && @proposal && !@proposal.current?(@source_options)
    end
    flash.now[:alert] = message
    render :new, status: status
  end

  def keep_edited_copy
    @previous_proposal = @proposal
    @proposal = nil
    @preview_requested = true
  end

  def recover_previous_proposal
    return keep_edited_copy unless @proposal.current?(@source_options)

    @selected_ids = @proposal.source_ids.map(&:to_s)
    @retained_proposal = true
  end

  def load_review(refresh_marker: false)
    @review_replies = @record.replies.preload(:latest_version, :author_membership).load
    @source_options = OutcomeSource.options(@record)
    @reply_review = OutcomeReplyReview.issue(@record, @membership, @review_replies) if refresh_marker
  end
end
