class HelpfulReactionsController < TeamAccessController
  before_action :require_welcome_seen

  def create
    change_reaction("付けました") do |entry|
      raise ActiveRecord::RecordNotFound if own_practice_outcome?(entry)

      HelpfulReaction.find_or_create_by!(record_entry: entry, membership: @membership)
    end
  end

  def destroy
    change_reaction("取り消しました") do |entry|
      HelpfulReaction.where(record_entry: entry, membership: @membership).delete_all
    end
  end

  private

  def own_practice_outcome?(entry)
    @team.trial? && @record.trial_sample_id == TrialSamples.practice(:id) && entry.kind == "outcome" &&
      entry.author_membership_id == @membership.id
  end

  def change_reaction(action, &)
    entry = @membership.with_lock do
      raise ActiveRecord::RecordNotFound if @membership.left_at?

      reaction_target.tap(&)
    end
    notice = "「#{helpers.record_reaction_label(@record)}」を#{action}。"
    return respond_to_list(entry, notice) if params[:from] == "list"
    return respond_to_share(entry, notice) if @record.direct_share?

    redirect_to team_record_path(@team, @record, record_list_options), status: :see_other, notice: notice
  end

  def epilogue_reaction?
    params[:from] == "trial_epilogue" && %w[plant party].include?(@record.trial_sample_id)
  end

  def respond_to_share(entry, notice)
    target = helpers.dom_id(entry, :helpful)
    respond_to do |format|
      format.turbo_stream { render_share_reaction(entry, target) }
      format.html do
        options = epilogue_reaction? ? { trial_epilogue: 1 } : record_list_options
        path = team_record_path(@team, @record, options.merge(anchor: target))
        redirect_to path, status: :see_other, notice: notice
      end
    end
  end

  def render_share_reaction(entry, target)
    @helpful = HelpfulReactionSummary.new(@record.id, @membership)
    view_locals = { record: @record, entry: entry, epilogue: epilogue_reaction? }
    stream = turbo_stream.replace(target, method: :morph, partial: "records/helpful_reaction", locals: view_locals)
    render turbo_stream: stream
  end

  def respond_to_list(entry, notice)
    respond_to do |format|
      format.turbo_stream { render_list_reactions(entry) }
      format.html do
        redirect_to team_records_path(@team, list_reaction_options(entry)), status: :see_other, notice: notice
      end
    end
  end

  def list_reaction_options(entry)
    return record_list_options.merge(anchor: helpers.dom_id(@record)) unless entry.shared_comment?

    record_list_options.merge(open_comment: entry.id, anchor: helpers.dom_id(entry, :comment))
  end

  def render_list_reactions(entry)
    entries = @record.record_entries
    @entries = @record.direct_share? ? [ entry ] : entries.where(kind: HelpfulReaction::TARGET_KINDS).select(:id, :kind)
    @helpful = HelpfulReactionSummary.new(@record.id, @membership)
    render :update
  end

  def reaction_target
    @record = @team.records.where(status: "completed").lock.find(params[:record_id])
    @record.record_entries.where(kind: HelpfulReaction::TARGET_KINDS).find(params[:entry_id])
  end
end
