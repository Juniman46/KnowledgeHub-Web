class DirectSharesController < RecordPostsController
  FORM_CLASS = DirectShareForm

  def confirm
    return render :new if params[:edit]
    return render :new, status: :unprocessable_content unless @form.valid?

    @confirmation = verifier.generate(@form.attributes_for_confirmation)
  end

  def create
    record = @form.save!(@membership)
    redirect_to team_record_path(@team, record, sort: @sort), status: :see_other, notice: "対応結果をチームに共有しました。"
  rescue DirectShareForm::SubmissionConflict
    @form.submission_key = issue_key
    @form.errors.add(:base, "この投稿は別の内容で共有済みです。新しい記録として共有する場合は、入力内容を確認してください。")
    render :new, status: :conflict
  rescue ActiveModel::ValidationError
    render :new, status: :unprocessable_content
  end

  private

  def permitted_fields
    super + [ { additional_category_ids: [] } ]
  end
end
