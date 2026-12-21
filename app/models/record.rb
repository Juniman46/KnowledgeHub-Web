class Record < ApplicationRecord
  include ConsultationCompletion
  include ConsultationWithdrawal

  # The detail page shows the published original (including corrections) and the latest reply/outcome.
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
          SELECT body FROM entry_versions WHERE entry_id = entry.id AND (version_no = 1 OR correction_author_name IS NOT NULL)
          ORDER BY version_no DESC LIMIT 1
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

    pattern = "%#{sanitize_sql_like(keyword)}%"
    # Give the bind the same name as the filtered search parameter for SQL logging.
    attribute = ActiveRecord::Relation::QueryAttribute.new("q", pattern, type_for_attribute("title"))
    where(KEYWORD_MATCH, pattern: Arel::Nodes::BindParam.new(attribute))
  end

  # Resolve on every read. A later withdrawal must hide the source even from an old citation.
  def self.citation_source(team_id, id, lock: false)
    return unless id.to_s.match?(/\A[1-9]\d*\z/)

    lock(lock).find_by(id: id, team_id: team_id, origin: "consultation", status: %w[open completed])
  end

  def quoted_record
    Record.citation_source(team_id, quoted_record_id)
  end

  # An ungrouped citation can be the start of its own thread.
  def consultation_thread_key
    consultation_thread_id || id
  end

  def consultation_thread_members
    visible = Record.where(team_id: team_id, origin: "consultation", status: %w[open completed])
    visible.where(id: consultation_thread_key).or(visible.where(consultation_thread_id: consultation_thread_key))
  end

  def consultation?
    origin == "consultation"
  end

  def direct_share?
    origin == "direct_share"
  end

  def studio_sample?
    submission_key.to_s.start_with?(StudioSamples.key_prefix(team_id))
  end

  def trial_sample_id
    submission_key.delete_prefix(StudioSamples.key_prefix(team_id)) if studio_sample? && team.trial?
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
end
