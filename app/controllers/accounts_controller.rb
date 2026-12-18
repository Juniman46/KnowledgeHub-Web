class AccountsController < ApplicationController
  before_action :protect_invitation_form
  before_action :require_login

  def show
    @user = current_user
    @teams = @user.active_teams.order(:name).load
    @representative_team_ids = @user.memberships.active.where(role: "representative").pluck(:team_id)
    load_invitations
  end

  def state
    code_id = InvitationCode.active.where(user: current_user, kind: "id").pick(:id)
    qr_id = active_qr&.id if params[:qr] == "1"
    render json: { state: invitation_state(inbox.pluck(:id), code_id, qr_id) }
  end

  private

  def load_invitations
    @invitation_code = InvitationCode.issue!(@user)
    @qr_code = active_qr if params[:qr] == "1"
    @received_invitations = inbox.preload(:team, issuer: :user).load
    @invitation_state = invitation_state(@received_invitations.map(&:id), @invitation_code.id, @qr_code&.id)
  end

  def inbox
    PersonalInvitation.available.where(recipient: current_user).order(id: :desc)
  end

  def active_qr
    InvitationCode.active.find_by(user: current_user, kind: "qr")
  end

  def invitation_state(invitations, code_id, qr_id)
    Digest::SHA256.hexdigest([ current_user.id, invitations, code_id, qr_id ].to_json)
  end
end
