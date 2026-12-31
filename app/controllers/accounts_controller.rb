class AccountsController < ApplicationController
  before_action :protect_invitation_form
  before_action :require_login
  before_action :prioritize_pending_team_invitation, only: :show

  def show
    @user = current_user
    @teams = @user.normal_teams.order(:name).load
    @representative_team_ids = @user.memberships.active.where(role: "representative").pluck(:team_id)
    @received_invitations = inbox.preload(:team, issuer: :user).load
    @choosing_team = choosing_team?
    load_invitations
  end

  def state
    code_id = InvitationCode.active.where(user: current_user, kind: "id").pick(:id)
    qr_id = active_qr&.id if params[:qr] == "1"
    render json: { state: invitation_state(inbox.pluck(:id), code_id, qr_id) }
  end

  private

  def choosing_team?
    @teams.empty? && @received_invitations.empty? && params[:code] != "1" && params[:qr] != "1"
  end

  def load_invitations
    @invitation_code = InvitationCode.issue!(@user) unless @choosing_team
    @qr_code = active_qr if params[:qr] == "1"
    code_id = @invitation_code&.id || InvitationCode.active.where(user: @user, kind: "id").pick(:id)
    @invitation_state = invitation_state(@received_invitations.map(&:id), code_id, @qr_code&.id)
  end

  def inbox
    current_user.available_personal_invitations.order(id: :desc)
  end

  def active_qr
    InvitationCode.active.find_by(user: current_user, kind: "qr")
  end

  def invitation_state(invitations, code_id, qr_id)
    Digest::SHA256.hexdigest([ current_user.id, invitations, code_id, qr_id ].to_json)
  end
end
