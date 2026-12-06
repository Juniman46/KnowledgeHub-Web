class RecordsController < ApplicationController
  before_action :no_store
  before_action :require_login

  def index
    @team = current_user.active_teams.find_by(id: params[:team_id])
    return head :not_found unless @team

    @records = @team.records.load
  end
end
