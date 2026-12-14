class DirectShareForm < RecordPostForm
  class SubmissionConflict < StandardError; end

  attr_accessor :adopted_body
  attr_writer :additional_category_ids

  validates :adopted_body, presence: { message: "掲載案の本文を入力してください。" }, unless: -> { adopted_body.nil? }
  validates :submission_key, presence: true
  validate :available_additional_categories

  def additional_categories
    category_selection.categories
  end

  def additional_category_ids
    category_selection.ids
  end

  def published_body
    adopted_body || body
  end

  def attributes_for_confirmation
    super.merge("additional_category_ids" => additional_category_ids, "adopted_body" => adopted_body)
  end

  def save!(membership)
    membership.with_lock(requires_new: true) do
      raise ActiveRecord::RecordNotFound if membership.left_at?
      raise ActiveModel::ValidationError, self unless valid?

      existing = membership.team.records.find_by(submission_key: submission_key)
      next replay(existing, membership) if existing

      publish!(membership)
    end
  end

  private

  def publish!(membership)
    record = create_record_with_original!(membership, origin: "direct_share", status: "completed")
    record.additional_categories = additional_categories
    outcome = RecordEntry.publish!(record: record, membership: membership, kind: "outcome", body: published_body)
    OutcomeSource.capture_direct!(outcome, record.original_entry.published_version) if adopted_body
    record
  end

  def category_selection
    AdditionalCategorySelection.new(@additional_category_ids, primary_id: category&.id)
  end

  def available_additional_categories
    errors.add(:additional_category_ids, "を選び直してください") unless category_selection.valid?
  end

  def replay(record, membership)
    raise ActiveRecord::RecordNotFound unless record.origin == "direct_share"
    raise ActiveRecord::RecordNotFound unless record.opened_by_membership_id == membership.id
    raise SubmissionConflict unless same_content?(record)

    record
  end

  def same_content?(record)
    record.title == title && record.primary_category == category && category_selection.matches?(record) &&
      same_publication?(record)
  end

  def same_publication?(record)
    original = record.original_entry.published_version
    return false unless original&.body == body

    outcome = record.outcome_entry
    return adopted_body.nil? unless outcome

    was_adopted = OutcomeSource.exists?(outcome: outcome, source_version: original)
    return !was_adopted if adopted_body.nil?

    was_adopted && outcome.published_version&.body == adopted_body
  end
end
