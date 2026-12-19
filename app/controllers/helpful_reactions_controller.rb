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

  def change_reaction(action)
    @membership.with_lock do
      raise ActiveRecord::RecordNotFound if @membership.left_at?

      yield reaction_target
    end
    notice = "「#{helpers.record_reaction_label(@record)}」を#{action}。"
    if params[:from] == "list"
      respond_to_list(notice)
    else
      redirect_to team_record_path(@team, @record, record_list_options), status: :see_other, notice: notice
    end
  end

  def respond_to_list(notice)
    respond_to do |format|
      format.turbo_stream { render_list_reactions }
      format.html do
        options = record_list_options.merge(anchor: helpers.dom_id(@record))
        redirect_to team_records_path(@team, options), status: :see_other, notice: notice
      end
    end
  end

  def render_list_reactions
    @entries = @record.record_entries.where(kind: HelpfulReaction::TARGET_KINDS).select(:id, :kind)
    @helpful = HelpfulReactionSummary.new(@record.id, @membership)
    render :update
  end

  def reaction_target
    @record = @team.records.where(status: "completed").lock.find(params[:record_id])
    @record.record_entries.where(kind: HelpfulReaction::TARGET_KINDS).find(params[:entry_id])
  end
end
