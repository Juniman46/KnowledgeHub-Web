class Team < ApplicationRecord
  has_many :memberships
  has_many :records, -> { where.not(status: "withdrawn") }

  validates :name, presence: true
end
