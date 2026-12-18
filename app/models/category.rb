class Category < ApplicationRecord
  belongs_to :team, optional: true
  has_many :record_categories
  has_many :records, through: :record_categories

  scope :visible_to, ->(team_id) { where(team_id: [ nil, team_id ]) }

  validates :name, presence: true, uniqueness: { scope: :team_id }
  validate :keep_scope_when_used, on: :update, if: :will_save_change_to_team_id?

  def visible_to?(team_id)
    self.team_id.nil? || self.team_id == team_id
  end

  private

  def keep_scope_when_used
    errors.add(:team_id, "は使用中のカテゴリでは変更できません") if record_categories.exists?
  end
end
