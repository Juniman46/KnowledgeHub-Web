class DirectSharesController < RecordPostsController
  FORM_CLASS = DirectShareForm

  before_action :load_form, only: %i[confirm polish]
  before_action :load_proposal, only: :confirm, if: :proposal_action?
  helper_method :proposal_token

  def polish
    return render :new, status: :unprocessable_content unless @form.valid?

    @form.adopted_body = TextPolisher.generate(texts: [ @form.body ]).first
  rescue TextPolisher::Error => e
    @form.errors.add(:base, e.message)
    render :new, status: :unprocessable_content
  end

  def confirm
    return render :new if params[:edit] || params[:edit_fields] == "1"
    return render :polish if params[:edit_proposal] == "1"
    return render(@form.adopted_body.nil? ? :new : :polish, status: :unprocessable_content) unless @form.valid?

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

  def polish_purpose
    "direct-share-preview/#{@membership.id}/#{@form.submission_key}"
  end

  def proposal_token
    @source_token || verifier.generate(@form.body, purpose: polish_purpose)
  end

  def proposal_action?
    %i[use_proposal edit_proposal edit_fields].any? { |action| params[action] == "1" }
  end

  def load_proposal
    @source_token = params[:source_token].to_s
    unless source_matches?
      @form.errors.add(:base, "原文を確認し、もう一度「整う」を押してください。")
      return render :new, status: :unprocessable_content
    end

    @form.adopted_body = params[:proposal_body].is_a?(String) ? params[:proposal_body] : ""
  end

  def source_matches?
    @form.body.present? && verifier.verified(@source_token, purpose: polish_purpose) == @form.body
  end

  def permitted_fields
    super + [ { additional_category_ids: [] } ]
  end
end
