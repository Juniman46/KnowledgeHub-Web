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

    load_detail
  end

  def create_reply
    @reply_form = ReplyForm.new(entry_fields(:reply))
    save_entry(@reply_form, "返信を投稿しました。")
  end

  def create_addendum
    @addendum_form = AddendumForm.new(entry_fields(:addendum))
    save_entry(@addendum_form, "経験を追記しました。")
  end

  private

  def save_entry(form, notice)
    @record = @team.records.find(params[:record_id])
    if form.save(@record, @membership)
      redirect_to team_record_path(@team, @record, sort: ("title" if @sort == "title")),
                  status: :see_other, notice: notice
    else
      load_detail
      render :show, status: :unprocessable_content
    end
  end

  def load_detail
    load_replies if @record.consultation?
    @addenda = @record.completed? ? @record.addenda.preload(:latest_version).load : []
    return if @addendum_form || !@record.accepts_addendum_from?(@membership)

    @addendum_form = AddendumForm.new(submission_key: SecureRandom.uuid)
  end

  def load_replies
    @replies = @record.replies.preload(:latest_version).load
    @reply_form ||= ReplyForm.new(submission_key: SecureRandom.uuid) if @record.accepts_reply_from?(@membership)
  end

  def entry_fields(scope)
    fields = params[scope]
    fields.is_a?(ActionController::Parameters) ? fields.permit(:body, :submission_key) : {}
  end

  def set_sort
    @sort = params[:sort] == "title" ? "title" : "updated"
  end

  def order_records(records)
    return records.order(Arel.sql('records.title COLLATE "ja-x-icu"'), :id) if @sort == "title"

    records.order(updated_at: :desc, id: :desc)
  end
end
