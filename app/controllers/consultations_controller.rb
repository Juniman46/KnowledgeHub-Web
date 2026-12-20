class ConsultationsController < RecordPostsController
  FORM_CLASS = ConsultationForm
  before_action :load_form, only: %i[confirm suggest]

  def suggest
    title = @form.title
    return invalid_confirmation unless @form.valid?

    proposal = ConsultationSuggestion.call(membership: @membership, title: title, body: @form.body,
                                           allow_ai: params[:use_ai] == "1")
    return head :not_found unless Membership.uncached { Membership.active.exists?(id: @membership.id) }

    render json: proposal.merge(matches: match_panel)
  end

  def confirm
    return edit_draft if params[:edit] || params[:quote]
    return invalid_confirmation unless @form.valid?

    prepare_confirmation
    respond_to do |format|
      format.html
      format.json { render json: preview }
    end
  end

  def create
    return head :unprocessable_content unless valid_thread_choice?

    @form.group_with_source = params[:group_with_source] == "1"
    record = @form.save!(@membership, photo: params.dig(:consultation, :photo))
    redirect_after_post(record)
  rescue ConsultationForm::SubmissionConflict
    @form.submission_key = issue_key
    @form.errors.add(:base, "別の内容で投稿済みです。新たに相談する場合は、内容と写真をもう一度確認してください。")
    render :new, status: :conflict
  rescue ActiveModel::ValidationError
    render :new, status: :unprocessable_content
  end

  private

  def valid_thread_choice?
    choice = params[:group_with_source]
    choice.nil? || (@form.quoted_record_id.present? && %w[0 1].include?(choice))
  end

  def redirect_after_post(record)
    if record.quoted_record_id?
      notice = record.consultation_thread_id? ? "過去の相談と1枚にまとめて投稿しました。" : "引用元を残し、別の相談として投稿しました。"
      # A filter from the source may hide the new consultation.
      redirect_to team_records_path(@team), status: :see_other, notice: notice
    else
      notice = "相談を投稿できました！" if @team.trial?
      redirect_to team_record_path(@team, record, record_list_options), status: :see_other, notice: notice
    end
  end

  def edit_draft
    quote = params[:edit] == "remove" ? "" : params[:quote]
    if quote.is_a?(String) && quote != @form.quoted_record_id.to_s
      @form.quoted_record_id = quote.presence
      @form.consultation_supplement = nil
    end
    render :new
  end

  def prepare_confirmation
    @confirmation = verifier.generate(@form.attributes_for_confirmation)
    @matches_panel = match_panel if @form.quoted_record_id.blank?
  end

  def preview
    { confirmation: @confirmation, category: @form.category.name, title: @form.title, matches: @matches_panel,
      citation: render_to_string(partial: "consultations/confirmed_quote", formats: [ :html ]) }
  end

  def match_panel
    records = ConsultationMatch.find(team: @team, title: @form.title, body: @form.body)
    render_to_string(partial: "consultations/matches", formats: [ :html ],
                     locals: { records: records, interactive: request.format.json? })
  rescue StandardError => e
    # Optional matching must never block confirmation or log the draft or SQL.
    Rails.logger.warn("Consultation matching failed (#{e.class})")
    helpers.tag.p("似た相談を探せませんでした。このまま投稿できます。", class: "composer-hint")
  end

  def invalid_confirmation
    respond_to do |format|
      format.html { render :new, status: :unprocessable_content }
      format.json { render json: { errors: @form.errors.full_messages }, status: :unprocessable_content }
    end
  end

  def permitted_fields
    super + %i[photo_digest quoted_record_id consultation_supplement]
  end
end
