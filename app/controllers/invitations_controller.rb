class InvitationsController < ApplicationController
  before_action :protect_account_link
  before_action :require_login, only: :create

  def show
    return open_link if params.key?(:token)
    return unavailable unless load_invitation

    @user = current_user
    @already_member = @user.memberships.active.exists?(team_id: @invitation.team_id) if @user
  end

  def create
    return unavailable unless load_invitation && matches_preview?

    case @invitation.accept!(current_user)
    when :joined, :already_member
      session.delete(:pending_team_invitation_id)
      redirect_to team_welcome_path(@invitation.team_id), status: :see_other
    else
      unavailable
    end
  end

  def destroy
    session.delete(:pending_team_invitation_id)
    redirect_to current_user ? account_path : new_session_path, status: :see_other
  end

  private

  # Keep only the verified reference across login. Never pass the token to registration or email.
  def open_link
    session.delete(:pending_team_invitation_id)
    invitation = TeamInvitation.locate(params[:token])
    return unavailable unless invitation

    session[:pending_team_invitation_id] = invitation.id
    redirect_to invitation_path, status: :see_other
  end

  def load_invitation
    id = session[:pending_team_invitation_id]
    @invitation = TeamInvitation.available.find_by(id: id) if id
  end

  # A second tab could have opened another link or signed in as another user.
  def matches_preview?
    params[:invitation_id] == @invitation.id.to_s && params[:user_id] == current_user.id.to_s
  end

  def unavailable
    session.delete(:pending_team_invitation_id) unless @invitation
    @user = current_user
    render :unavailable, status: :gone
  end
end
