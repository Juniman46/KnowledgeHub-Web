class RecordsController < ApplicationController
  before_action :no_store
  before_action :require_login
  before_action :require_active_team
  before_action :set_sort

  def index
    records = @team.records.includes(
      :primary_category,
      original_entry: :latest_version,
      outcome_entry: :latest_version,
      addenda: :latest_version
    )
    @records = order_records(records)
  end

  def ask
    @heading = "みんなに聞く"
    @availability = "相談の投稿フォームは準備中です。"
    render :entry
  end

  def share
    @heading = "みんなに共有する"
    @availability = "直接共有の投稿フォームは準備中です。"
    render :entry
  end

  private

  def require_active_team
    @team = current_user.active_teams.find_by(id: params[:team_id])
    head :not_found unless @team
  end

  def set_sort
    @sort = params[:sort] == "title" ? "title" : "updated"
  end

  def order_records(records)
    return records.order(Arel.sql('records.title COLLATE "ja-x-icu"'), :id) if @sort == "title"

    records.order(updated_at: :desc, id: :desc)
  end
end
