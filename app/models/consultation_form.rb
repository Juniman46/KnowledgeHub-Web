class ConsultationForm
  include ActiveModel::Model

  attr_accessor :category_id, :title, :body, :submission_key, :membership_id

  validates :title, presence: { message: "を入力してください" }
  validates :body, presence: { message: "を入力してください" }
  validate :available_category

  def attributes_for_confirmation
    { "category_id" => category_id, "title" => title, "body" => body,
      "submission_key" => submission_key, "membership_id" => membership_id }
  end

  def category
    Category.find_by(id: category_id)
  end

  def save!(membership)
    membership.with_lock do
      raise ActiveRecord::RecordNotFound if membership.left_at?

      existing = membership.team.records.find_by(submission_key: submission_key)
      return existing if existing

      create_record!(membership)
    end
  end

  private

  def available_category
    errors.add(:category_id, "を選んでください") unless category
  end

  def create_record!(membership)
    record = membership.team.records.create!(title: title, origin: "consultation", status: "open",
                                             opened_by_membership: membership, submission_key: submission_key)
    record.record_categories.create!(category: category, is_primary: true)
    entry = record.record_entries.create!(kind: "original", author_membership: membership,
                                          author_name: membership.user.display_name, published_at: Time.current)
    entry.entry_versions.create!(version_no: 1, body: body, editor_membership: membership)
    record
  end
end
