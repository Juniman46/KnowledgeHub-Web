class TeamInvitationsController < RepresentativeAccessController
  rate_limit to: 20, within: 5.minutes, only: :create, by: -> { @membership.id }, with: lambda {
    redirect_to team_invitations_path(@team), alert: "しばらく待ってから発行してください。", status: :see_other
  }

  def index
    @invitations = TeamInvitation.available.where(team: @team).order(id: :desc)
    @sent_invitations = pending_invitations.preload(:recipient).load
    @joined_invitation = recent_join
    @invitation_state = invitation_state(@sent_invitations.map(&:id), @joined_invitation&.id)
    show_issued_link(flash[:issued_invitation_token])
  end

  def create
    return link_unconfigured if link_options[:host].blank?

    _, token = TeamInvitation.issue!(@membership)
    return head :not_found unless token

    flash[:issued_invitation_token] = token
    redirect_to team_invitations_path(@team), status: :see_other
  end

  def destroy
    invitation = TeamInvitation.find_by(team: @team, id: params[:id])
    return head :not_found unless invitation
    return already_closed unless invitation.revoke!(@membership)

    redirect_to team_invitations_path(@team), notice: "招待リンクを取り消しました。", status: :see_other
  end

  private

  def link_options
    Rails.application.config.action_mailer.default_url_options || {}
  end

  def link_unconfigured
    redirect_to team_invitations_path(@team), alert: "招待用のURLが未設定です。運営者にご連絡ください。", status: :see_other
  end

  def already_closed
    redirect_to team_invitations_path(@team), alert: "このリンクはすでに無効か、使用済みです。", status: :see_other
  end

  def show_issued_link(token)
    invitation = TeamInvitation.locate(token)
    return unless invitation && invitation.team_id == @team.id && invitation.issuer_id == @membership.id

    @issued_invitation = invitation
    @invitation_url = Rails.application.routes.url_helpers.invitation_url(**link_options, token:)
  end
end
