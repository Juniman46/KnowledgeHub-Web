class ReceivedInvitationsController < ApplicationController
  before_action :protect_account_link
  before_action :require_login
  before_action :load_received_invitation

  def accept
    return unavailable unless @invitation.accept!(current_user) == :joined

    redirect_to team_welcome_path(@invitation.team_id), status: :see_other
  end

  def destroy
    return unavailable unless @invitation.decline!(current_user)

    redirect_to account_path, notice: "参加を見送りました。", status: :see_other
  end

  private

  def load_received_invitation
    return head :not_found unless params[:user_id] == current_user.id.to_s

    @invitation = PersonalInvitation.find_by(recipient: current_user, id: params[:id])
    head :not_found unless @invitation
  end

  def unavailable
    redirect_to account_path, alert: "この招待はもう使えません。現在の参加状況をご確認ください。", status: :see_other
  end
end
