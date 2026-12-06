class ConsultationsController < TeamAccessController
  before_action :load_sort
  before_action :require_welcome_seen
  before_action :load_form, only: :confirm

  def new
    @form = ConsultationForm.new(category_id: params[:category_id], submission_key: issue_key)
  end

  def confirm
    return render :new if params[:edit]
    return render :new, status: :unprocessable_content unless @form.valid?

    @confirmation = verifier.generate(@form.attributes_for_confirmation)
  end

  def create
    data = verifier.verified(params[:confirmation].to_s)
    return head :unprocessable_content unless data && data["membership_id"] == @membership.id

    @form = ConsultationForm.new(data.except("membership_id"))
    return render :new, status: :unprocessable_content unless @form.valid?

    record = @form.save!(@membership)
    redirect_to team_record_path(@team, record), status: :see_other
  end

  private

  def load_sort
    @sort = params[:sort] == "title" ? "title" : nil
  end

  def require_welcome_seen
    redirect_to team_welcome_path(@team) unless @membership.welcome_seen_at?
  end

  def load_form
    input = params.fetch(:consultation, ActionController::Parameters.new)
    @form = ConsultationForm.new(input.permit(:category_id, :title, :body, :submission_key))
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
