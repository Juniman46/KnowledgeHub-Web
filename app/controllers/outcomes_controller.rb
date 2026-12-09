class OutcomesController < TeamAccessController
  before_action :require_welcome_seen
  before_action :load_record

  def new
    head :not_found unless @record.open_consultation_by?(@membership)
  end

  def create
    @body = outcome_body
    case @record.complete_consultation!(membership: @membership, body: @body)
    when :completed, :already_completed
      redirect_to team_record_path(@team, @record, sort: @sort), status: :see_other,
                  notice: "対応結果を記録し、相談を完結しました。"
    when :blank
      render_error("対応結果を入力してください。", :unprocessable_content)
    when :conflict
      @conflict = true
      render_error("すでに別の対応結果が記録されています。今回の入力は保存されていません。", :conflict)
    end
  end

  private

  def load_record
    @record = @team.records.find(params[:record_id])
    @sort = "title" if params[:sort] == "title"
  end

  def outcome_body
    fields = params[:outcome]
    fields.permit(:body)[:body] if fields.is_a?(ActionController::Parameters)
  end

  def render_error(message, status)
    flash.now[:alert] = message
    render :new, status: status
  end
end
