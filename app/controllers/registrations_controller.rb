class RegistrationsController < ApplicationController
  around_action { |_controller, action| I18n.with_locale(:ja, &action) }
  before_action :no_store
  before_action :load_pending_user, only: %i[pending correct_email]
  rate_limit to: 10, within: 5.minutes, only: :create, name: "signup"
  rate_limit to: 5, within: 5.minutes, only: :correct_email, name: "confirm"

  rescue_from ActiveRecord::RecordNotUnique, with: :email_already_registered

  def new
    @user = User.new
  end

  def create
    @user = User.new(params.expect(user: %i[display_name email password]))
    if @user.save
      session[:pending_registration_id] = @user.id
      send_confirmation(@user.confirmation_delivery)
      redirect_to pending_registration_path, status: :see_other
    else
      render :new, status: :unprocessable_content
    end
  end

  def pending; end

  def correct_email
    delivery = @user.correct_unverified_email(params.expect(user: [ :email ])[:email])
    if delivery
      send_confirmation(delivery)
      redirect_to pending_registration_path, notice: "確認メールを再送しました。", status: :see_other
    elsif @user.errors.any?
      render :pending, status: :unprocessable_content
    else
      redirect_to new_session_path, status: :see_other
    end
  end

  private

  def load_pending_user
    @user = User.find_by(id: session[:pending_registration_id], email_verified_at: nil)
    @pending_email = @user&.email
    redirect_to new_registration_path unless @user
  end

  def email_already_registered
    @user.errors.add(:email, :taken)
    render(action_name == "create" ? :new : :pending, status: :unprocessable_content)
  end

  def send_confirmation(delivery)
    AccountMailer.email_confirmation(*delivery).deliver_later if delivery
  end
end
