class RecordPostsController < TeamAccessController
  before_action :load_sort
  before_action :require_welcome_seen
  before_action :load_form, only: :confirm
  before_action :load_confirmed_form, only: :create

  def new
    @form = self.class::FORM_CLASS.new(category_id: record_list_options[:category_id], submission_key: issue_key)
  end

  private

  def load_sort
    @sort = "title" if params[:sort] == "title"
  end

  def load_form
    input = params[post_scope]
    attributes = input.is_a?(ActionController::Parameters) ? input.permit(*permitted_fields) : {}
    @form = self.class::FORM_CLASS.new(attributes)
    @form.submission_key = issue_key unless valid_key?(@form.submission_key)
    @form.membership_id = @membership.id
  end

  def load_confirmed_form
    data = verifier.verified(params[:confirmation].to_s)
    return head :unprocessable_content unless data && data["membership_id"] == @membership.id

    @form = self.class::FORM_CLASS.new(data.except("membership_id"))
    render :new, status: :unprocessable_content unless @form.valid?
  end

  def permitted_fields
    %i[category_id title body submission_key]
  end

  def issue_key
    verifier.generate([ @membership.id, SecureRandom.uuid ], purpose: :submission)
  end

  def valid_key?(key)
    verifier.verified(key.to_s, purpose: :submission)&.first == @membership.id
  end

  def post_scope
    controller_name.singularize.to_sym
  end

  def verifier
    Rails.application.message_verifier(post_scope)
  end
end
