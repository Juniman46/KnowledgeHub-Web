class AccountsController < ApplicationController
  before_action :no_store
  before_action :require_login

  def show
    @user = current_user
    @teams = @user.active_teams.order(:name).load
  end
end
