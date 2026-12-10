class HelpfulReactionsController < TeamAccessController
  before_action :require_welcome_seen

  def create
    change_reaction("「助かった」を付けました。") do |entry|
      HelpfulReaction.find_or_create_by!(record_entry: entry, membership: @membership)
    end
  end

  def destroy
    change_reaction("「助かった」を取り消しました。") do |entry|
      HelpfulReaction.where(record_entry: entry, membership: @membership).delete_all
    end
  end

  private

  def change_reaction(notice)
    @membership.with_lock do
      raise ActiveRecord::RecordNotFound if @membership.left_at?

      yield reaction_target
    end
    redirect_to team_record_path(@team, @record, record_list_options), status: :see_other, notice: notice
  end

  def reaction_target
    @record = @team.records.where(status: "completed").lock.find(params[:record_id])
    @record.record_entries.where(kind: HelpfulReaction::TARGET_KINDS).find(params[:entry_id])
  end
end
