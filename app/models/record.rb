class Record < ApplicationRecord
  belongs_to :team
  belongs_to :opened_by_membership, class_name: "Membership"
  has_one :photo, dependent: :destroy
  has_many :record_categories
  has_many :categories, through: :record_categories
  has_one :primary_record_category, -> { where(is_primary: true) }, class_name: "RecordCategory"
  has_one :primary_category, through: :primary_record_category, source: :category

  has_many :record_entries
  has_one :original_entry, -> { where(kind: "original") }, class_name: "RecordEntry"
  has_many :replies, -> { where(kind: "reply").order(:published_at, :id) }, class_name: "RecordEntry"
  has_one :outcome_entry, -> { where(kind: "outcome") }, class_name: "RecordEntry"
  has_many :addenda, -> { where(kind: "addendum").order(published_at: :desc, id: :desc) }, class_name: "RecordEntry"
  has_many :progress_notes, -> { where(kind: "progress").order(:published_at, :id) }, class_name: "RecordEntry"

  validates :title, :origin, :status, presence: true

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

  def summary_entry
    completed? ? outcome_entry : original_entry
  end

  def progress_editable_by?(membership)
    consultation? && status == "open" && opened_by_membership_id == membership.id
  end
end
