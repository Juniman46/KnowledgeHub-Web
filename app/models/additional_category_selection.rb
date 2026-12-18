class AdditionalCategorySelection
  attr_reader :ids

  def initialize(values, primary_id:, team_id:)
    @team_id = team_id
    @ids = (Array(values).map(&:to_s).reject(&:empty?).uniq - [ primary_id.to_s ]).sort
  end

  def categories
    @categories ||= Category.visible_to(@team_id).where(id: ids).order(:id).to_a
  end

  def valid?
    ids == categories.map { |category| category.id.to_s }.sort
  end

  def matches?(record)
    ids == record.additional_category_ids.map(&:to_s).sort
  end
end
