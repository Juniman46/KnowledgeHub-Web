class PersonalInvitationsController < RepresentativeAccessController
  before_action :match_representative, except: :state
  rate_limit to: 30, within: 5.minutes, only: %i[preview create], by: -> { current_user.id }, with: lambda {
    redirect_to team_invitations_path(@team), alert: "しばらく待ってからお試しください。", status: :see_other
  }

  def state
    render json: { state: invitation_state(pending_invitations.pluck(:id), recent_join&.id) }
  end

  def preview
    @code = InvitationCode.preview(params[:invite_code], @membership)
    return unavailable unless @code

    @confirmation = @code.signed_id(purpose: confirmation_purpose, expires_in: 10.minutes)
  end

  def create
    invitation = PersonalInvitation.issue!(@membership, confirmed_code)
    return unavailable unless invitation

    message = if PersonalInvitationNotifier.deliver(invitation)
                "招待を送りました。本人が参加を確定するまでお待ちください。"
              else
                "ナレハブに招待が届きました。メール通知はできなかったので、本人にアカウント画面をご案内ください。"
              end
    redirect_to team_invitations_path(@team), notice: message, status: :see_other
  end

  def destroy
    invitation = PersonalInvitation.find_by(team: @team, id: params[:id])
    return head :not_found unless invitation
    return unavailable unless invitation.revoke!(@membership)

    redirect_to team_invitations_path(@team), notice: "招待を取り消しました。", status: :see_other
  end

  private

  def match_representative
    head :not_found unless params[:membership_id] == @membership.id.to_s
  end

  def confirmation_purpose
    "personal-invitation/#{@team.id}/#{@membership.id}/#{current_user.id}"
  end

  def confirmed_code
    token = params[:confirmation]
    InvitationCode.find_signed(token, purpose: confirmation_purpose) if token.is_a?(String)
  end

  def unavailable
    redirect_to team_invitations_path(@team), status: :see_other,
                                              alert: "招待できませんでした。招待の状況と最新のID・QRコードをご確認ください。"
  end
end
