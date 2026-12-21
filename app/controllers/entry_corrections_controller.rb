class EntryCorrectionsController < TeamAccessController
  before_action :require_welcome_seen
  before_action :load_entry
  before_action :require_author, only: %i[edit update]

  def show
    @published = @entry.published_version
    @left_mark = "（退会）" if @entry.author_membership.left_at?
    @corrections = @entry.entry_versions.where.not(correction_author_name: nil).order(:version_no)
  end

  def edit
    @body = @entry.displayed_version&.body
  end

  def update
    fields = correction_fields
    @body = fields[:body]
    case @entry.correct_body!(member: @membership, body: @body, base_version: fields[:base_version])
    when :blank
      render_problem("訂正する本文を入力してください。", :unprocessable_content)
    when :conflict
      render_problem("別の画面で訂正されています。最新の本文と入力内容を見比べてください。", :conflict)
    else
      redirect_after_correction
    end
  end

  private

  def redirect_after_correction
    if @entry.shared_comment?
      flash[:comment_notice] = [ @entry.id, "訂正を保存しました。" ]
      options = record_list_options.merge(anchor: view_context.dom_id(@entry, :comment))
      redirect_to team_record_path(@team, @record, options), status: :see_other
    else
      redirect_to team_record_path(@team, @record, record_list_options), status: :see_other, notice: "訂正を保存しました。"
    end
  end

  def correction_fields
    fields = params[:correction]
    fields.is_a?(ActionController::Parameters) ? fields.permit(:body, :base_version) : {}
  end

  def render_problem(message, status)
    @conflict = status == :conflict
    flash.now[:alert] = message
    render :edit, status: status
  end

  def load_entry
    @record = @team.records.find(params[:record_id])
    @entry = @record.record_entries.find(params[:entry_id])
    head :not_found unless @entry.public_correction_target? && @entry.latest_version
  end

  def require_author
    head :not_found unless @entry.correctable_by?(@membership)
  end
end
