class Team < ApplicationRecord
  has_many :memberships
  has_many :records

  validates :name, presence: true
end
