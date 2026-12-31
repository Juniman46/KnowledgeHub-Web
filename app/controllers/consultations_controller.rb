class ConsultationsController < RecordPostsController
  FORM_CLASS = ConsultationForm

  def confirm
    return render :new if params[:edit]
    return invalid_confirmation unless @form.valid?

    @confirmation = verifier.generate(@form.attributes_for_confirmation)
    respond_to do |format|
      format.html
      format.json { render json: { confirmation: @confirmation, category: @form.category.name } }
    end
  end

  def create
    record = @form.save!(@membership, photo: params.dig(:consultation, :photo))
    notice = "相談を投稿できました！" if @team.trial?
    redirect_to team_record_path(@team, record, record_list_options), status: :see_other, notice: notice
  rescue ActiveModel::ValidationError
    render :new, status: :unprocessable_content
  end

  private

  def invalid_confirmation
    respond_to do |format|
      format.html { render :new, status: :unprocessable_content }
      format.json { render json: { errors: @form.errors.full_messages }, status: :unprocessable_content }
    end
  end

  def permitted_fields
    super + %i[photo_digest]
  end
end
