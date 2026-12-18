class InvitationCodesController < ApplicationController
  before_action :protect_account_link
  before_action :require_login
  rate_limit to: 20, within: 5.minutes, by: -> { current_user.id }, with: lambda {
    redirect_to account_path, alert: "しばらく待ってから再発行してください。", status: :see_other
  }

  def create
    kind = params[:kind]
    return head :not_found unless params[:user_id] == current_user.id.to_s && InvitationCode::LIFETIMES.key?(kind)

    InvitationCode.issue!(current_user, kind:, regenerate: true)
    redirect_to kind == "qr" ? account_path(qr: 1) : account_path(code: 1), status: :see_other
  end
end
