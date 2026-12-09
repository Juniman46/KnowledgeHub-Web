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

    load_replies if @record.consultation?
  end

  def create_reply
    @record = @team.records.find(params[:record_id])
    @reply_form = ReplyForm.new(reply_fields)
    if @reply_form.save(@record, @membership)
      redirect_to team_record_path(@team, @record, sort: ("title" if @sort == "title")),
                  status: :see_other, notice: "返信を投稿しました。"
    else
      load_replies
      render :show, status: :unprocessable_content
    end
  end

  def share
    @heading = "みんなに共有する"
    @availability = "直接共有の投稿フォームは準備中です。"
    render :entry
  end

  private

  def load_replies
    @replies = @record.replies.preload(:latest_version).load
    @reply_form ||= ReplyForm.new(submission_key: SecureRandom.uuid) if @record.accepts_reply_from?(@membership)
  end

  def reply_fields
    fields = params[:reply]
    fields.is_a?(ActionController::Parameters) ? fields.permit(:body, :submission_key) : {}
  end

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
