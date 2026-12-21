class RecordPostForm
  include ActiveModel::Model

  attr_accessor :team_id, :category_id, :title, :body, :submission_key, :membership_id

  validates :title, :body, presence: { message: "を入力してください" }
  validate :available_category

  def attributes_for_confirmation
    { "category_id" => category_id, "title" => title, "body" => body,
      "submission_key" => submission_key, "membership_id" => membership_id }
  end

  def category
    Category.visible_to(team_id).find_by(id: category_id)
  end

  private

  def validate_for!(membership, context: nil)
    raise ActiveRecord::RecordNotFound if membership.left_at?

    self.team_id = membership.team_id
    raise ActiveModel::ValidationError, self unless valid?(context)
  end

  def available_category
    errors.add(:category_id, "を選んでください") unless category
  end

  def create_record_with_original!(membership, **attributes)
    record = membership.team.records.create!(title: title, opened_by_membership: membership,
                                             submission_key: submission_key, **attributes)
    record.record_categories.create!(category: category, is_primary: true)
    entry = record.record_entries.create!(kind: "original", author_membership: membership,
                                          author_name: membership.user.display_name, published_at: Time.current)
    entry.entry_versions.create!(version_no: 1, body: body, editor_membership: membership)
    record
  end
end
