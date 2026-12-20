class ConsultationResolutionsController < TeamAccessController
  before_action :require_welcome_seen

  DRAFT_FIELDS = %i[category_id title body original_title original_body proposed_title proposed_body
                    edited_title edited_body consultation_supplement had_photo].freeze

  def index
    @resolutions = ConsultationResolution.history(@membership).preload(:record).order(id: :desc)
  end

  def show
    @resolution = ConsultationResolution.history(@membership).find(params[:id])
    @record = @resolution.record
    @helpful = HelpfulReactionSummary.new(@record.id, @membership)
  end

  def create
    draft = params.expect(consultation: [ :submission_key, *DRAFT_FIELDS ]).to_h
    key = draft.delete("submission_key")
    return head :unprocessable_content unless signed_for_member?(key) && text_fields?(draft)

    resolution = ConsultationResolution.resolve!(@membership, params.expect(:record_id), key, draft)
    present_resolution(resolution)
  rescue ConsultationResolution::DraftConflict
    head :conflict
  rescue ActiveRecord::RecordInvalid
    head :unprocessable_content
  end

  def destroy
    resolution = ConsultationResolution.undo!(@membership, params[:id])
    @restored_draft = resolution.draft_payload
    @restore_quote = resolution.record
    @form = restored_form(resolution)
    flash.now[:notice] = "解決を取り消しました。写真はもう一度選んでください。" if resolution.had_photo?
    render "consultations/new"
  end

  private

  def present_resolution(resolution)
    path = team_consultation_resolution_path(@team, resolution)
    respond_to do |format|
      format.html { redirect_to path, status: :see_other }
      format.json { render json: { path: path } }
    end
  end

  def signed_for_member?(key)
    return false unless key.is_a?(String)

    Rails.application.message_verifier(:consultation).verified(key, purpose: :submission)&.first == @membership.id
  end

  def text_fields?(draft)
    draft.values.all? { |value| value.is_a?(String) && !value.include?("\0") }
  end

  def restored_form(resolution)
    fields = @restored_draft.slice("title", "body", "category_id")
    ConsultationForm.new(fields.merge(team_id: @team.id, submission_key: resolution.submission_key,
                                      quoted_record_id: @restore_quote.id,
                                      consultation_supplement: @restored_draft["consultation_supplement"]))
  end
end
