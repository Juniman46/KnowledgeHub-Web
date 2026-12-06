class TeamWelcomesController < TeamAccessController
  def show
    redirect_to team_records_path(@team) if @membership.welcome_seen_at?
  end

  def create
    now = Time.current
    current_user.memberships.active.where(id: @membership.id, welcome_seen_at: nil)
                .update_all(welcome_seen_at: now, updated_at: now)

    redirect_to team_records_path(@team), status: :see_other
  end
end
