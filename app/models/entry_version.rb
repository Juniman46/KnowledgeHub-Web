class EntryVersion < ApplicationRecord
  belongs_to :entry, class_name: "RecordEntry", inverse_of: :entry_versions
  belongs_to :editor_membership, class_name: "Membership"

  validates :body, presence: true
  validates :version_no, numericality: { only_integer: true, greater_than: 0 }
end
