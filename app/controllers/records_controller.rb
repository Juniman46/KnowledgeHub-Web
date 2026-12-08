class RecordsController < TeamAccessController
  before_action :require_welcome_seen
  before_action :set_sort

  def index
    records = @team.records.includes(
      :primary_category, :photo,
      original_entry: :latest_version,
      outcome_entry: :latest_version,
      addenda: :latest_version
    )
    @records = order_records(records)
  end

  def show
    @record = @team.records.find_by(id: params[:id])
    return head :not_found unless @record

    @replies = @record.replies.preload(:latest_version).load if @record.consultation?
  end

  def share
    @heading = "みんなに共有する"
    @availability = "直接共有の投稿フォームは準備中です。"
    render :entry
  end

  private

  def require_welcome_seen
    redirect_to team_welcome_path(@team) unless @membership.welcome_seen_at?
  end

  def set_sort
    @sort = params[:sort] == "title" ? "title" : "updated"
  end

  def order_records(records)
    return records.order(Arel.sql('records.title COLLATE "ja-x-icu"'), :id) if @sort == "title"

    records.order(updated_at: :desc, id: :desc)
  end
end
