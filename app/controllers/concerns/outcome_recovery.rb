module OutcomeRecovery
  ERRORS = {
    blank: [ "対応結果を入力してください。", :unprocessable_content ],
    invalid_categories: [ "追加カテゴリを選び直してください。", :unprocessable_content ],
    new_replies: [ "返信が追加・訂正されました。最新の内容を読んでから、対応結果を確定してください。", :conflict ],
    changed_actor: [ "完結できる担当者が変わりました。今回の入力は保存されていません。", :conflict ],
    conflict: [ "すでに別の内容で完結しています。今回の入力は保存されていません。", :conflict ]
  }.freeze
  private_constant :ERRORS

  private

  def load_review(refresh_marker: false)
    @review_replies = @record.replies.preload(:latest_version, :author_membership).load
    @source_options = OutcomeSource.options(@record)
    @reply_review = OutcomeReplyReview.issue(@record, @membership, @review_replies) if refresh_marker
  end

  def trial_save_error(error)
    raise error unless @team.trial? && action_name == "create"

    @record.reload
    @conflict = !@record.open_consultation_by?(@membership)
    load_review(refresh_marker: true) unless @conflict
    flash.now[:alert] = "対応結果を保存できませんでした。入力内容を確認して、もう一度お試しください。"
    render :new, status: :unprocessable_content
  end

  def invalid_sources
    keep_edited_copy
    render_preview_error("選んだ発言が変更されたか、掲載案と選択が一致しません。使う文章を選び直してください。")
  end

  def render_preview_error(message)
    return head :not_found unless refresh_completion?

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
    matches = @proposal.matches_selection?(@selected_ids, @result_input)
    return keep_edited_copy unless matches && @proposal.current?(@source_options)

    @retained_proposal = true
  end
end
