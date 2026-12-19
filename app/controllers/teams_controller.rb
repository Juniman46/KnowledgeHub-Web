class TeamsController < ApplicationController
  before_action :protect_invitation_form
  before_action :require_login
  before_action :prioritize_pending_team_invitation
  helper_method :current_user

  def new
    return team_unavailable unless current_user.can_start_team?

    @new_team = Team.new
  end

  def create
    return head :not_found unless params[:user_id] == current_user.id.to_s

    @new_team = build_team
    return team_unavailable unless save_team

    flash[:created_team_id] = @new_team.id
    redirect_to team_welcome_path(@new_team), status: :see_other
  rescue ActiveRecord::RecordInvalid => e
    render_invalid_team(e)
  end

  private

  def build_team
    name = params.expect(team: [ :name ])[:name]
    @submitted_name = name if name.is_a?(String)
    Team.new(name: @submitted_name.to_s.gsub(/\A[[:space:]]+|[[:space:]]+\z/, ""))
  end

  def save_team
    current_user.with_lock(requires_new: true) do
      next false unless current_user.can_start_team?

      @new_team.save!
      @new_team.memberships.create!(user: current_user, role: "representative", joined_at: Time.current)
    end
  end

  def render_invalid_team(error)
    @new_team.errors.add(:base, "チームを作成できませんでした。もう一度お試しください。") unless error.record == @new_team
    render :new, status: :unprocessable_content
  end

  def team_unavailable
    redirect_to account_path, alert: "現在の所属と招待をご確認ください。", status: :see_other
  end
end
