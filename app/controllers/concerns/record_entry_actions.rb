module RecordEntryActions
  def create_reply
    @reply_form = ReplyForm.new(entry_fields(:reply))
    save_entry(@reply_form) { "返信を投稿しました。" }
  end

  def create_addendum
    @addendum_form = AddendumForm.new(entry_fields(:addendum))
    save_entry(@addendum_form) { @record.direct_share? ? "コメントを投稿しました。" : "経験を追記しました。" }
  end

  private

  def save_entry(form, &)
    @record = @team.records.find(params[:record_id])
    result = form.save(@record, @membership)
    if request.format.json? && form.is_a?(ReplyForm)
      render_reader_reply(result, &)
    else
      render_entry_result(result, &)
    end
  end

  def render_entry_result(result)
    case result
    when :closed
      render :closed_reply, status: :conflict
    when false
      load_detail
      render :show, status: :unprocessable_content
    else
      redirect_after_entry(result, yield)
    end
  end

  def redirect_after_entry(entry, notice)
    if entry.shared_comment?
      flash[:comment_notice] = [ entry.id, notice ]
      options = record_list_options.merge(anchor: view_context.dom_id(entry, :comment))
      redirect_to team_record_path(@team, @record, options), status: :see_other
    else
      redirect_to team_record_path(@team, @record, record_list_options), status: :see_other, notice: notice
    end
  end

  def entry_fields(scope)
    fields = params[scope]
    fields.is_a?(ActionController::Parameters) ? fields.permit(:body, :submission_key) : {}
  end

  def render_reader_reply(result)
    if result == :closed
      render json: { errors: [ "入力中に相談が完結しました。返信は送信されていません。" ] }, status: :conflict
    elsif !result
      render json: { errors: @reply_form.errors.messages.values.flatten }, status: :unprocessable_content
    elsif result.entry_versions.find_by(version_no: 1)&.body != @reply_form.body
      render json: { errors: [ "別の内容で返信済みです。記録を開き直して確認してください。" ], key_used: true }, status: :conflict
    else
      render json: { notice: yield }
    end
  end
end
