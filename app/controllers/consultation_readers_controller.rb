class ConsultationReadersController < TeamAccessController
  before_action :require_welcome_seen

  def show
    record = Record.citation_source(@team.id, params[:id])
    return head :not_found unless record

    html = render_to_string(partial: "consultations/reader", formats: [ :html ],
                            locals: { record: record, entries: published_entries(record) })
    render json: { html: html, title: record.title, status: record.status, reply: reply_options(record) }
  end

  private

  def published_entries(record)
    kinds = %w[original reply progress]
    kinds += %w[outcome addendum] if record.completed?
    record.record_entries.where(kind: kinds).preload(:latest_version, :author_membership)
          .order(:published_at, :id).group_by(&:kind)
  end

  def reply_options(record)
    return unless record.accepts_reply_from?(@membership)

    { url: team_record_replies_path(@team, record), key: SecureRandom.uuid }
  end
end
