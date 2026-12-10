class DirectShareForm < RecordPostForm
  class SubmissionConflict < StandardError; end

  attr_writer :additional_category_ids

  validates :submission_key, presence: true
  validate :available_additional_categories

  def additional_categories
    category_selection.categories
  end

  def additional_category_ids
    category_selection.ids
  end

  def attributes_for_confirmation
    super.merge("additional_category_ids" => additional_category_ids)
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
    RecordEntry.publish!(record: record, membership: membership, kind: "outcome", body: body)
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
      record.original_entry.entry_versions.find_by(version_no: 1)&.body == body
  end
end
