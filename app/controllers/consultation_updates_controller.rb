class ConsultationUpdatesController < TeamAccessController
  before_action :require_welcome_seen

  def show
    record = @team.records.where(origin: "consultation", status: %w[open completed]).find(params[:record_id])
    replies = record.record_entries.where(kind: "reply").where.not(author_membership_id: @membership.id)
    render json: { latest_reply_id: replies.maximum(:id).to_i, completed: record.completed? }
  end
end
