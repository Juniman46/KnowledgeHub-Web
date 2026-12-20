module TrialEpilogue
  extend ActiveSupport::Concern

  included do
    helper_method :trial_epilogue_shares
  end

  private

  def trial_epilogue?
    return false unless params[:trial_epilogue] == "1" && @team.trial? && @record.direct_share?
    return false unless trial_epilogue_shares&.value?(@record)

    trial_epilogue_discovered?
  end

  def trial_epilogue_discovered?
    @practice = @team.trial_sample(TrialSamples.practice(:id))
    trial_practice_discovered?(@practice)
  end

  # Older trials may not have the full pair. Keep their usual way back to the list.
  def trial_epilogue_shares
    return @trial_epilogue_shares if defined?(@trial_epilogue_shares)
    return unless @team.trial?

    keys = %w[plant party].map { |id| StudioSamples.key(@team, id) }
    records = @team.records.where(submission_key: keys, origin: "direct_share", status: "completed")
    shares = records.index_by(&:trial_sample_id)
    @trial_epilogue_shares = shares if shares.size == keys.size
  end
end
