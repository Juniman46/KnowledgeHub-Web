class ProgressNotesController < TeamAccessController
  before_action :require_welcome_seen
  before_action :load_owner_record
  before_action :load_submission, only: :update
  rescue_from ActiveRecord::StaleObjectError, with: :stale_editor

  def edit
    draft = Draft.progress_for(@record, @membership)
    @body = draft.body
    @revision = draft.progress_revision
  end

  def update
    save_progress!
    if params[:operation] == "share"
      redirect_to team_record_path(@team, @record, sort: @sort),
                  status: :see_other, notice: "対応経過をチームに共有しました。"
    else
      redirect_to edit_team_record_progress_note_path(@team, @record, sort: @sort),
                  status: :see_other, notice: "下書きを保存しました。"
    end
  end

  private

  def require_welcome_seen
    redirect_to team_welcome_path(@team) unless @membership.welcome_seen_at?
  end

  def load_owner_record
    @record = @team.records.find(params[:record_id])
    @sort = "title" if params[:sort] == "title"
    head :not_found unless @record.progress_editable_by?(@membership)
  end

  def load_submission
    fields = params.expect(progress_note: %i[body revision])
    @body = fields[:body]
    @revision = fields[:revision]
    return if %w[draft share].include?(params[:operation]) && @body.is_a?(String) && @body.present?

    flash.now[:alert] = "対応メモを入力し、保存方法を選んでください。"
    render :edit, status: :unprocessable_content
  end

  def save_progress!
    @membership.with_lock do
      @record.lock!
      raise ActiveRecord::RecordNotFound if @membership.left_at? || !@record.progress_editable_by?(@membership)

      draft = Draft.progress_for(@record, @membership)
      draft.write_progress!(body: @body, revision: @revision, share: params[:operation] == "share")
    end
  end

  def stale_editor
    @stale = true
    flash.now[:alert] = "別の画面で対応メモが更新されました。最新の下書きを確認してください。"
    render :edit, status: :conflict
  end
end
