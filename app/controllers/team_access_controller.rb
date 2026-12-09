class TeamAccessController < ApplicationController
  before_action :no_store
  before_action :require_login
  before_action :require_active_membership

  private

  def require_welcome_seen
    redirect_to team_welcome_path(@team) unless @membership.welcome_seen_at?
  end

  def require_active_membership
    @membership = current_user.memberships.active.find_by(team_id: params[:team_id])
    return head :not_found unless @membership

    @team = @membership.team
  end
end
