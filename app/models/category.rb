class Category < ApplicationRecord
  has_many :record_categories
  has_many :records, through: :record_categories

  validates :name, presence: true, uniqueness: true
end
