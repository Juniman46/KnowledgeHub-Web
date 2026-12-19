class RecordsController < TeamAccessController
  include TrialConsultationFlow
  include TrialEpilogue

  before_action :require_welcome_seen
  helper_method :record_search_keyword, :trial_search_version

  def index
    @category_id = record_list_options[:category_id]
    @records = order_records(list_records)
    @trial_search_hit = tutorial_result_in_list?(@records, trial_search_record) if trial_search_keyword
    remember_trial_practice_discovery(trial_search_record) if @trial_search_hit
    @team_has_records = team_has_records?
    @list_summaries = RecordListSummary.for_records(@records)
    @helpful = HelpfulReactionSummary.new(@records.map(&:id), @membership)
  end

  def show
    @record = @team.records.find_by(id: params[:id])
    return head :not_found unless @record

    load_detail
    render :trial_epilogue if trial_epilogue?
  end

  def search_result
    search_options = submitted_trial_search_options
    return head :not_found unless search_options

    options = record_list_options.except(:find_record, :q, :trial_result).merge(search_options)
    redirect_to team_records_path(@team, options), status: :see_other
  end

  def create_reply
    @reply_form = ReplyForm.new(entry_fields(:reply))
    save_entry(@reply_form) { "返信を投稿しました。" }
  end

  def create_addendum
    @addendum_form = AddendumForm.new(entry_fields(:addendum))
    save_entry(@addendum_form) { @record.direct_share? ? "コメントを投稿しました。" : "経験を追記しました。" }
  end

  private

  def save_entry(form)
    @record = @team.records.find(params[:record_id])
    case form.save(@record, @membership)
    when :closed
      render :closed_reply, status: :conflict
    when false
      load_detail
      render :show, status: :unprocessable_content
    else
      redirect_to team_record_path(@team, @record, record_list_options), status: :see_other, notice: yield
    end
  end

  def load_detail
    load_replies if @record.consultation?
    @reply_review = OutcomeReplyReview.issue(@record, @membership, @replies) if trial_unanswered_consultation?
    return unless @record.completed?

    @addenda = @record.addenda.preload(:latest_version, :author_membership).load
    @helpful = HelpfulReactionSummary.new(@record.id, @membership)
    return if @addendum_form || !@record.accepts_addendum_from?(@membership)

    @addendum_form = AddendumForm.new(submission_key: SecureRandom.uuid)
  end

  def load_replies
    @replies = @record.replies.preload(:latest_version, :author_membership).load
    @reply_form ||= ReplyForm.new(submission_key: SecureRandom.uuid) if @record.accepts_reply_from?(@membership)
  end

  def entry_fields(scope)
    fields = params[scope]
    fields.is_a?(ActionController::Parameters) ? fields.permit(:body, :submission_key) : {}
  end

  def team_has_records?
    return true if @records.present?

    filtered = @category_id.present? || record_search_keyword.present? || record_list_options[:kind].present?
    filtered && @team.records.exists?
  end

  def list_records
    records = @team.records.matching_keyword(record_search_keyword).includes(
      :primary_category, :additional_categories, :photo,
      original_entry: %i[latest_version author_membership],
      outcome_entry: %i[latest_version author_membership],
      addenda: %i[latest_version author_membership]
    )
    records = records.where(id: RecordCategory.where(category_id: @category_id).select(:record_id)) if @category_id
    filter_record_kind(records)
  end

  def filter_record_kind(records)
    case record_list_options[:kind]
    when "open" then records.where(origin: "consultation", status: "open")
    when "completed" then records.where(origin: "consultation", status: "completed")
    when "shared" then records.where(origin: "direct_share", status: "completed")
    else records
    end
  end

  def trial_search_keyword
    return @trial_search_keyword if defined?(@trial_search_keyword)

    @trial_search_keyword = trial_keyword_for(trial_search_record, trial_search_version&.body)
  end

  def trial_search_version
    @trial_search_version ||= trial_written_outcome(trial_search_record)&.latest_version
  end

  def record_search_keyword
    search_keyword || trial_search_keyword
  end

  def order_records(records)
    return records.order(Arel.sql('records.title COLLATE "ja-x-icu"'), :id) if record_list_options[:sort] == "title"

    records.order(updated_at: :desc, id: :desc)
  end
end
