class DirectSharesController < RecordPostsController
  include PolishingReview

  FORM_CLASS = DirectShareForm

  around_action { |_controller, action| I18n.with_locale(:ja, &action) }
  before_action :require_polishable_team, only: %i[polish resolve]
  before_action :load_form, only: %i[confirm polish resolve]
  before_action :load_proposal, only: %i[confirm polish resolve]
  helper_method :proposal_current?, :proposal_token

  rescue_from TextPolisher::Error do |error|
    @form.errors.add(:base, error.message)
    render :new, status: :unprocessable_content
  end

  def polish
    return render :new, status: :unprocessable_content unless @form.valid?

    @review = TextPolisher.review(texts: [ @form.body ], membership: @membership)
    return head :not_found unless Membership.uncached { Membership.active.exists?(id: @membership.id) }
    return render_questions if @review.questions.any?

    present_proposal(@review.texts.first)
  end

  def resolve
    return render :new, status: :unprocessable_content unless @form.valid?

    texts = resolved_texts
    present_proposal(texts.first) if texts
  end

  def confirm
    return render :new if returning_to_input?
    return render_unavailable_proposal if unavailable_proposal_requested?
    return render :polish if editing_proposal?

    @form.adopted_body = @proposal_body if adopting_proposal?
    return render_invalid_confirmation unless @form.valid?

    @confirmation = verifier.generate(@form.attributes_for_confirmation)
  end

  def create
    record = @form.save!(@membership)
    redirect_to team_record_path(@team, record, record_list_options), status: :see_other, notice: "チームに共有しました。"
  rescue DirectShareForm::SubmissionConflict
    @form.submission_key = issue_key
    @form.errors.add(:base, "この投稿は別の内容で共有済みです。新しい記録として共有する場合は、入力内容を確認してください。")
    render :new, status: :conflict
  rescue ActiveModel::ValidationError
    render :new, status: :unprocessable_content
  end

  private

  def review_context
    [ polish_purpose, @form.body.gsub(/\r\n?/, "\n") ]
  end

  def review_speakers
    [ @membership.user.display_name ]
  end

  def present_proposal(text)
    @proposal_body = text
    @proposal_original = @form.body
    @source_token = verifier.generate(@proposal_original, purpose: polish_purpose)
    render :polish
  end

  def polish_purpose
    "direct-share-preview/#{@membership.id}/#{@form.submission_key}"
  end

  def proposal_current?
    @form.adopted_body.present? || (@source_token.present? && @proposal_original == @form.body)
  end

  def proposal_token
    @source_token || verifier.generate(@form.body, purpose: polish_purpose)
  end

  def returning_to_input?
    params[:edit] || params[:edit_fields] == "1"
  end

  def unavailable_proposal_requested?
    (editing_proposal? || adopting_proposal?) && !proposal_current?
  end

  def editing_proposal?
    params[:edit_proposal] == "1"
  end

  def adopting_proposal?
    params[:use_proposal] == "1"
  end

  def load_proposal
    token = params[:source_token]
    body = params[:proposal_body]
    return unless token.is_a?(String) && body.is_a?(String)

    original = verifier.verified(token, purpose: polish_purpose)
    return unless original.is_a?(String) && original.present?

    @source_token = token
    @proposal_body = body
    @proposal_original = original
  end

  def render_unavailable_proposal
    message = if TextPolisher.available_for?(@membership)
                "原文を確認し、もう一度「整う」を押してください。"
              else
                "この掲載案は利用できません。入力した原文を確認して共有してください。"
              end
    @form.errors.add(:base, message)
    render :new, status: :unprocessable_content
  end

  def render_invalid_confirmation
    render(@form.adopted_body.nil? ? :new : :polish, status: :unprocessable_content)
  end

  def permitted_fields
    super + [ { additional_category_ids: [] } ]
  end
end
