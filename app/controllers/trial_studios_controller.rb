class TrialStudiosController < ApplicationController
  before_action :no_store
  before_action :require_login

  def show
    return head :not_found unless current_user.memberships.active.exists?

    @examples = TrialStudio.examples
    render layout: false
  end
end
