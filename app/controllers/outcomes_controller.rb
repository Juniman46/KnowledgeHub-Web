class OutcomesController < TeamAccessController
  before_action :require_welcome_seen
  before_action :load_record

  def new
    return head :not_found unless @record.open_consultation_by?(@membership)

    @additional_category_ids = @record.additional_category_ids
    load_review_replies
  end

  def create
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
    fields.is_a?(ActionController::Parameters) ? fields.permit(:body, :reply_review, additional_category_ids: []) : {}
  end

  def complete_outcome
    fields = outcome_fields
    @body = fields[:body]
    @additional_category_ids = fields[:additional_category_ids]
    @record.complete_consultation!(membership: @membership, body: @body,
                                   additional_category_ids: @additional_category_ids,
                                   reply_review: fields[:reply_review])
  end

  def render_error(result)
    message, status = ERRORS.fetch(result)
    @conflict = %i[conflict changed_actor].include?(result) || @record.completed?
    @new_replies = result == :new_replies
    load_review_replies unless @conflict
    flash.now[:alert] = message
    render :new, status: status
  end

  def load_review_replies
    @review_replies = @record.replies.preload(:latest_version, :author_membership).load
  end
end
