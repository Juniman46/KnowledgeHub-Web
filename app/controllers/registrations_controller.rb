class RegistrationsController < ApplicationController
  around_action { |_controller, action| I18n.with_locale(:ja, &action) }
  before_action :no_store

  def new
    @user = User.new
  end

  def create
    @user = User.new(params.expect(user: %i[display_name email password]))
    if @user.save
      session[:pending_registration_id] = @user.id
      redirect_to pending_registration_path, status: :see_other
    else
      render :new, status: :unprocessable_content
    end
  rescue ActiveRecord::RecordNotUnique
    @user.errors.add(:email, :taken)
    render :new, status: :unprocessable_content
  end

  def pending
    @pending_email = User.where(id: session[:pending_registration_id], email_verified_at: nil).pick(:email)
    redirect_to new_registration_path unless @pending_email
  end
end
