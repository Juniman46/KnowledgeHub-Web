class RepresentativeAccessController < TeamAccessController
  before_action :protect_invitation_form
  before_action :require_representative

  private

  def require_representative
    head :not_found if @team.trial? || @membership.role != "representative"
  end

  def pending_invitations
    PersonalInvitation.available.where(team: @team).order(id: :desc)
  end

  def recent_join
    members = @team.memberships.active.select(:user_id)
    PersonalInvitation.where(team: @team, issuer: @membership, accepted_at: 1.day.ago.., recipient_id: members)
                      .order(accepted_at: :desc).first
  end

  def invitation_state(invitations, joined_id)
    Digest::SHA256.hexdigest([ @membership.id, invitations, joined_id ].to_json)
  end
end
