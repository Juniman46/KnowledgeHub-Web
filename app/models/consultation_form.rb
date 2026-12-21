require "digest"

class ConsultationForm < RecordPostForm
  include ActiveModel::Validations::Callbacks

  class SubmissionConflict < StandardError; end

  attr_reader :photo_digest
  attr_accessor :quoted_record_id, :consultation_supplement, :group_with_source

  before_validation :supply_title
  validates :submission_key, presence: true
  validate :valid_photo_digest
  validate :valid_citation

  def photo_digest=(digest)
    @photo_digest = digest == "" ? nil : digest
  end

  def attributes_for_confirmation
    super.merge("photo_digest" => photo_digest, "quoted_record_id" => quoted_record_id,
                "consultation_supplement" => consultation_supplement)
  end

  def quoted_record
    source = Record.citation_source(team_id, quoted_record_id, lock: validation_context == :publish)
    source unless source&.submission_key == submission_key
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
      validate_for!(membership, context: :publish)
      verify_confirmed_photo!(photo)
      existing_record(membership) || publish!(membership, photo)
    end
  end

  private

  def supply_title
    self.title = ConsultationSuggestion.local_title(body) if title.blank? && body.present?
  end

  def valid_citation
    @publication_thread_id = nil
    return if quoted_record_id.blank? && consultation_supplement.blank? && !group_with_source

    # Derive the thread only from the signed source, re-checked under lock on publish.
    if (source = quoted_record)
      @publication_thread_id = source.consultation_thread_key if group_with_source
      return
    end

    errors.add(:base, "引用元が見つかりません。引用を外すか、もう一度選んでください。")
  end

  def existing_record(membership)
    resolved = ConsultationResolution.exists?(owner_membership_id: membership.id, submission_key: submission_key)
    raise ActiveRecord::RecordNotFound if resolved

    existing = Record.find_by(team_id: membership.team_id, submission_key: submission_key)
    return unless existing
    raise ActiveRecord::RecordNotFound unless ConsultationAccess.owner?(existing, membership)
    raise ActiveRecord::RecordNotFound if existing.status == "withdrawn"

    raise SubmissionConflict unless same_content?(existing)

    existing
  end

  def same_content?(record)
    record.title == title && record.primary_category == category &&
      record.original_entry.published_version.body == body && same_citation?(record)
  end

  def same_citation?(record)
    record.quoted_record_id.to_s == quoted_record_id.to_s && record.consultation_thread_id == @publication_thread_id &&
      record.consultation_supplement == consultation_supplement.presence
  end

  def publish!(membership, photo)
    record = create_record_with_original!(membership, origin: "consultation", status: "open",
                                                      quoted_record_id: quoted_record_id.presence,
                                                      consultation_thread_id: @publication_thread_id,
                                                      consultation_supplement: consultation_supplement.presence)
    Photo.store!(record, photo) if photo.present?
    record
  end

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
