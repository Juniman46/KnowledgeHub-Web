class RecordEntry < ApplicationRecord
  belongs_to :record
  belongs_to :author_membership, class_name: "Membership"
  has_many :entry_versions, foreign_key: :entry_id, inverse_of: :entry
  has_one :latest_version, -> { order(version_no: :desc) }, class_name: "EntryVersion", foreign_key: :entry_id

  validates :author_name, :kind, :published_at, presence: true
end
