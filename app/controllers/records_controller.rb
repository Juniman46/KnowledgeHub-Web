class RecordsController < TeamAccessController
  include TrialConsultationFlow

  before_action :require_welcome_seen

  def index
    load_trial_search
    @category_id = record_list_options[:category_id]
    @records = order_records(list_records)
    load_list_metadata
  end

  def load_list_metadata
    @trial_search_hit = @trial_search_keyword && @records.any? { |record| record.id == @trial_search_record.id }
    @team_has_records = @records.present? || (filtered_list? && @team.records.exists?)
    @list_summaries = RecordListSummary.for_records(@records)
    @helpful = HelpfulReactionSummary.new(@records.map(&:id), @membership)
  end
  private :load_list_metadata

  def show
    @record = @team.records.find_by(id: params[:id])
    return head :not_found unless @record

    load_detail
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

  def filtered_list?
    @category_id.present? || record_list_options[:q].present? || record_list_options[:kind].present?
  end

  def list_records
    records = @team.records.matching_keyword(record_list_options[:q]).includes(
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

  def load_trial_search
    return unless @team.trial? && params.values_at(:q, :kind, :category_id).all?(&:nil?)

    @trial_search_record = trial_owned_consultation(params[:find_record], status: "completed")
    body = trial_written_outcome(@trial_search_record)&.latest_version&.body
    @trial_search_keyword = trial_keyword_from(body)
  end

  def trial_keyword_from(body)
    return if body.blank?
    return TrialSamples.practice(:sample_search) if body == TrialSamples.practice(:example_answer)

    text = body.split(/[、。！？!?\r\n]+/).filter_map { |part| cleaned_search_keyword(part) }.first || body
    cleaned_search_keyword(text.grapheme_clusters.first(12).join)
  end

  def search_keyword
    @trial_search_keyword || super
  end

  def order_records(records)
    return records.order(Arel.sql('records.title COLLATE "ja-x-icu"'), :id) if record_list_options[:sort] == "title"

    records.order(updated_at: :desc, id: :desc)
  end
end
