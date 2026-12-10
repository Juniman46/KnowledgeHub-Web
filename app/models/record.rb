class Record < ApplicationRecord
  # The detail page shows the first original and the latest reply/outcome.
  # An open card can also show the latest original in its summary.
  KEYWORD_MATCH = <<~SQL.squish.freeze
    records.title ILIKE :pattern OR EXISTS (
      SELECT 1 FROM record_entries AS entry
      WHERE entry.record_id = records.id AND (
        (entry.kind = 'original' AND (
          records.origin = 'consultation' OR records.status <> 'completed' OR NOT EXISTS (
            SELECT 1 FROM record_entries AS outcome WHERE outcome.record_id = records.id AND outcome.kind = 'outcome'
          )
        ) AND (
          SELECT body FROM entry_versions WHERE entry_id = entry.id AND version_no = 1
        ) ILIKE :pattern)
        OR ((
          (entry.kind = 'original' AND records.status <> 'completed') OR
          (entry.kind = 'reply' AND records.origin = 'consultation') OR
          (entry.kind = 'outcome' AND records.status = 'completed')
        ) AND (
          SELECT body FROM entry_versions WHERE entry_id = entry.id ORDER BY version_no DESC LIMIT 1
        ) ILIKE :pattern)
      )
    )
  SQL

  belongs_to :team
  belongs_to :opened_by_membership, class_name: "Membership"
  has_one :photo, dependent: :destroy
  has_many :record_categories
  has_many :categories, through: :record_categories
  has_one :primary_record_category, -> { where(is_primary: true) }, class_name: "RecordCategory"
  has_one :primary_category, through: :primary_record_category, source: :category
  has_many :secondary_record_categories, -> { where(is_primary: false) }, class_name: "RecordCategory"
  has_many :additional_categories, through: :secondary_record_categories, source: :category

  has_many :record_entries
  has_one :original_entry, -> { where(kind: "original") }, class_name: "RecordEntry"
  has_many :replies, -> { where(kind: "reply").order(:published_at, :id) }, class_name: "RecordEntry"
  has_one :outcome_entry, -> { where(kind: "outcome") }, class_name: "RecordEntry"
  has_many :addenda, -> { where(kind: "addendum").order(published_at: :desc, id: :desc) }, class_name: "RecordEntry"
  has_many :progress_notes, -> { where(kind: "progress").order(:published_at, :id) }, class_name: "RecordEntry"

  validates :title, :origin, :status, presence: true

  def self.matching_keyword(keyword)
    return all if keyword.blank?

    where(KEYWORD_MATCH, pattern: "%#{sanitize_sql_like(keyword)}%")
  end

  def consultation?
    origin == "consultation"
  end

  def completed?
    status == "completed"
  end

  def accepts_reply_from?(membership)
    consultation? && status == "open" && membership.team_id == team_id &&
      !membership.left_at? && membership.id != opened_by_membership_id
  end

  def accepts_addendum_from?(membership)
    completed? && membership.team_id == team_id && !membership.left_at?
  end

  def summary_entry
    completed? ? outcome_entry : original_entry
  end

  def open_consultation_by?(membership)
    status == "open" && consultation_owner?(membership)
  end
  alias progress_editable_by? open_consultation_by?

  def complete_consultation!(membership:, body:, additional_category_ids: nil)
    membership.with_lock do
      lock!
      raise ActiveRecord::RecordNotFound unless consultation_owner?(membership)

      selection = AdditionalCategorySelection.new(additional_category_ids || self.additional_category_ids,
                                                  primary_id: primary_record_category&.category_id)
      complete_outcome(membership, body, selection)
    end
  end

  private

  def consultation_owner?(membership)
    consultation? && opened_by_membership_id == membership.id && team_id == membership.team_id && !membership.left_at?
  end

  def complete_outcome(membership, body, selection)
    return :invalid_categories unless selection.valid?
    return replay_outcome(body, selection) if completed?
    raise ActiveRecord::RecordNotFound unless status == "open"
    return :blank unless body.is_a?(String) && body.present?

    publish_outcome(membership, body, selection)
  end

  def publish_outcome(membership, body, selection)
    if outcome_entry
      return :conflict unless outcome_entry.author_membership_id == membership.id

      confirm_existing_outcome!(membership, body)
    else
      RecordEntry.publish!(record: self, membership: membership, kind: "outcome", body: body)
    end
    self.additional_categories = selection.categories
    update!(status: "completed")
    :completed
  end

  def confirm_existing_outcome!(membership, body)
    version = outcome_entry.latest_version
    unless version&.body == body
      outcome_entry.entry_versions.create!(version_no: version&.version_no.to_i + 1, body: body,
                                           editor_membership: membership)
    end
    outcome_entry.update!(published_at: Time.current, author_name: membership.user.display_name)
  end

  def replay_outcome(body, selection)
    version = outcome_entry&.latest_version
    version && version.body == body && selection.matches?(self) ? :already_completed : :conflict
  end
end
