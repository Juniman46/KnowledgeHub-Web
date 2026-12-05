class Membership < ApplicationRecord
  belongs_to :user
  belongs_to :team

  scope :active, -> { where(left_at: nil) }

  validates :role, inclusion: { in: %w[member representative] }
  validates :joined_at, presence: true
  validates :left_at, comparison: { greater_than_or_equal_to: :joined_at }, allow_nil: true,
                      if: -> { joined_at.present? }
  validates :user_id, uniqueness: { scope: :team_id, conditions: -> { where(left_at: nil) } },
                      if: -> { left_at.nil? }
end
