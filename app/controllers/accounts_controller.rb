class AccountsController < ApplicationController
  before_action :no_store
  before_action :require_login

  def show
    @user = current_user
    @team_names = @user.memberships.active.joins(:team).order("teams.name").pluck("teams.name")
  end
end
