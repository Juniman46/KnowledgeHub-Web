class ConsultationsController < TeamAccessController
  before_action :load_sort
  before_action :require_welcome_seen
  before_action :load_form, only: :confirm
  before_action :load_confirmed_form, only: :create

  def new
    @form = ConsultationForm.new(category_id: params[:category_id], submission_key: issue_key)
  end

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
    redirect_to team_record_path(@team, record, sort: @sort), status: :see_other
  rescue ActiveModel::ValidationError
    render :new, status: :unprocessable_content
  end

  private

  def load_confirmed_form
    data = verifier.verified(params[:confirmation].to_s)
    return head :unprocessable_content unless data && data["membership_id"] == @membership.id

    @form = ConsultationForm.new(data.except("membership_id"))
    render :new, status: :unprocessable_content unless @form.valid?
  end

  def invalid_confirmation
    respond_to do |format|
      format.html { render :new, status: :unprocessable_content }
      format.json { render json: { errors: @form.errors.full_messages }, status: :unprocessable_content }
    end
  end

  def load_sort
    @sort = params[:sort] == "title" ? "title" : nil
  end

  def require_welcome_seen
    redirect_to team_welcome_path(@team) unless @membership.welcome_seen_at?
  end

  def load_form
    input = params.fetch(:consultation, ActionController::Parameters.new)
    @form = ConsultationForm.new(input.permit(:category_id, :title, :body, :submission_key, :photo_digest))
    @form.submission_key = issue_key unless valid_key?(@form.submission_key)
    @form.membership_id = @membership.id
  end

  def issue_key
    verifier.generate([ @membership.id, SecureRandom.uuid ], purpose: :submission)
  end

  def valid_key?(key)
    verifier.verified(key.to_s, purpose: :submission)&.first == @membership.id
  end

  def verifier
    Rails.application.message_verifier(:consultation)
  end
end
