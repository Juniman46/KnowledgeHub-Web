class RecordCategory < ApplicationRecord
  belongs_to :record
  belongs_to :category

  validate :category_visible_to_record

  private

  def category_visible_to_record
    return unless category && record

    errors.add(:category, "を選び直してください") unless category.visible_to?(record.team_id)
  end
end
