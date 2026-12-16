class RecordsController < TeamAccessController
  before_action :require_welcome_seen

  def index
    @category_id = record_list_options[:category_id]
    records = @team.records.matching_keyword(record_list_options[:q]).includes(
      :primary_category, :additional_categories, :photo,
      original_entry: :latest_version,
      outcome_entry: %i[latest_version author_membership],
      addenda: %i[latest_version author_membership]
    )
    records = records.where(id: RecordCategory.where(category_id: @category_id).select(:record_id)) if @category_id
    @records = order_records(records)
    @helpful_totals = helpful_totals(@records)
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

  def helpful_totals(records)
    HelpfulReaction.joins(:record_entry).where(record_entries: { record_id: records.map(&:id) })
                   .group("record_entries.record_id").count
  end

  def save_entry(form, notice)
    @record = @team.records.find(params[:record_id])
    case form.save(@record, @membership)
    when :closed
      render :closed_reply, status: :conflict
    when false
      load_detail
      render :show, status: :unprocessable_content
    else
      redirect_to team_record_path(@team, @record, record_list_options), status: :see_other, notice: notice
    end
  end

  def load_detail
    load_replies if @record.consultation?
    return unless @record.completed?

    @addenda = @record.addenda.preload(:latest_version, :author_membership).load
    load_helpful_reactions
    return if @addendum_form || !@record.accepts_addendum_from?(@membership)

    @addendum_form = AddendumForm.new(submission_key: SecureRandom.uuid)
  end

  def load_helpful_reactions
    reactions = HelpfulReaction.where(record_entry_id: @record.record_entries.select(:id))
    member_reacted = Arel.sql("BOOL_OR(membership_id = ?)", @membership.id)
    @helpful_by_entry = reactions.group(:record_entry_id).pluck(:record_entry_id, Arel.sql("COUNT(*)"), member_reacted)
                                 .to_h { |entry_id, count, reacted| [ entry_id, [ count, reacted ] ] }
  end

  def load_replies
    @replies = @record.replies.preload(:latest_version, :author_membership).load
    @reply_form ||= ReplyForm.new(submission_key: SecureRandom.uuid) if @record.accepts_reply_from?(@membership)
  end

  def entry_fields(scope)
    fields = params[scope]
    fields.is_a?(ActionController::Parameters) ? fields.permit(:body, :submission_key) : {}
  end

  def order_records(records)
    return records.order(Arel.sql('records.title COLLATE "ja-x-icu"'), :id) if record_list_options[:sort] == "title"

    records.order(updated_at: :desc, id: :desc)
  end
end
