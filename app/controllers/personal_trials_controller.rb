class PersonalTrialsController < ApplicationController
  before_action :protect_invitation_form
  before_action :require_login
  before_action :prioritize_pending_team_invitation

  def create
    return head :not_found unless params[:user_id] == current_user.id.to_s

    team = PersonalTrial.start!(current_user)
    return redirect_to account_path, status: :see_other unless team

    redirect_to team_records_path(team), status: :see_other
  rescue ActiveRecord::RecordNotFound, ActiveRecord::RecordInvalid
    redirect_to account_path, alert: "体験チームを準備できませんでした。もう一度お試しください。", status: :see_other
  end
end
