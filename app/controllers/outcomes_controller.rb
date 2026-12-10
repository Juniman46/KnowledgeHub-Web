class OutcomesController < TeamAccessController
  before_action :require_welcome_seen
  before_action :load_record

  def new
    return head :not_found unless @record.open_consultation_by?(@membership)

    @additional_category_ids = @record.additional_category_ids
  end

  def create
    case complete_outcome
    when :completed, :already_completed
      redirect_to_record
    when :blank
      render_error("対応結果を入力してください。", :unprocessable_content)
    when :invalid_categories
      render_error("追加カテゴリを選び直してください。", :unprocessable_content)
    when :conflict
      render_error("すでに別の内容で完結しています。今回の入力は保存されていません。", :conflict)
    end
  end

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
    fields.is_a?(ActionController::Parameters) ? fields.permit(:body, additional_category_ids: []) : {}
  end

  def complete_outcome
    fields = outcome_fields
    @body = fields[:body]
    @additional_category_ids = fields[:additional_category_ids]
    @record.complete_consultation!(membership: @membership, body: @body,
                                   additional_category_ids: @additional_category_ids)
  end

  def render_error(message, status)
    @conflict = status == :conflict
    flash.now[:alert] = message
    render :new, status: status
  end
end
