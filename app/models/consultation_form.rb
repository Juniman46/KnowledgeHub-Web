require "digest"

class ConsultationForm
  include ActiveModel::Model

  attr_accessor :category_id, :title, :body, :submission_key, :membership_id
  attr_reader :photo_digest

  validates :title, presence: { message: "を入力してください" }
  validates :body, presence: { message: "を入力してください" }
  validate :available_category
  validate :valid_photo_digest

  def photo_digest=(digest)
    @photo_digest = digest == "" ? nil : digest
  end

  def attributes_for_confirmation
    { "category_id" => category_id, "title" => title, "body" => body,
      "submission_key" => submission_key, "membership_id" => membership_id,
      "photo_digest" => photo_digest }
  end

  def category
    Category.find_by(id: category_id)
  end

  def valid_photo?(upload)
    return true if upload.blank?

    error = Photo.upload_error(upload)
    return true unless error

    errors.add(:photo, error)
    false
  end

  def save!(membership, photo: nil)
    membership.with_lock(requires_new: true) do
      raise ActiveRecord::RecordNotFound if membership.left_at?

      verify_confirmed_photo!(photo)
      existing = membership.team.records.find_by(submission_key: submission_key)
      return existing if existing

      record = create_record!(membership)
      Photo.store!(record, photo) if photo.present?
      record
    end
  end

  private

  def valid_photo_digest
    return if photo_digest.nil?
    return if photo_digest.is_a?(String) && photo_digest.match?(/\A[0-9a-f]{64}\z/)

    errors.add(:photo, "をもう一度選んで確認してください")
  end

  def verify_confirmed_photo!(upload)
    raise ActiveModel::ValidationError, self unless valid_photo?(upload)

    digest = Digest::SHA256.file(upload.tempfile.path).hexdigest if upload.present?
    return if digest == photo_digest

    errors.add(:photo, "が確認時と一致しません。もう一度選んで確認してください")
    raise ActiveModel::ValidationError, self
  end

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
