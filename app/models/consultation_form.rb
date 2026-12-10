require "digest"

class ConsultationForm < RecordPostForm
  attr_reader :photo_digest

  validate :valid_photo_digest

  def photo_digest=(digest)
    @photo_digest = digest == "" ? nil : digest
  end

  def attributes_for_confirmation
    super.merge("photo_digest" => photo_digest)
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
      existing = Record.find_by(team: membership.team, submission_key: submission_key)
      raise ActiveRecord::RecordNotFound if existing&.status == "withdrawn"
      return existing if existing

      record = create_record_with_original!(membership, origin: "consultation", status: "open")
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
end
