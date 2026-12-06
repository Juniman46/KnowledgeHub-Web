class Record < ApplicationRecord
  belongs_to :team
  belongs_to :opened_by_membership, class_name: "Membership"

  validates :title, :origin, :status, presence: true
end
