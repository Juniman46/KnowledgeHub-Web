class TrialTerminologiesController < TeamAccessController
  before_action :require_welcome_seen

  def create
    return head :not_found unless @team.trial?

    @team.remember_trial_terminology!
    head :no_content
  end
end
