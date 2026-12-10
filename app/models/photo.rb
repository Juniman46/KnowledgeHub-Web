class Photo < ApplicationRecord
  CONTENT_TYPES = %w[image/jpeg image/png].freeze
  INVALID_FORMAT = "にはJPEGまたはPNGの画像を選んでください".freeze
  MAX_BYTES = 5.megabytes

  belongs_to :record
  has_one_attached :image, dependent: :purge_later do |attachment|
    attachment.variant :thumbnail, resize_to_limit: [ 240, 240 ]
  end

  validates :storage_key, presence: true
  validate :image_matches_storage_key

  def self.upload_error(upload)
    return INVALID_FORMAT unless %i[tempfile content_type original_filename].all? { |field| upload.respond_to?(field) }
    return "は5 MiB以内にしてください" if upload.tempfile.size > MAX_BYTES

    upload.tempfile.rewind
    detected = Marcel::MimeType.for(upload.tempfile)
    upload.tempfile.rewind
    return INVALID_FORMAT unless CONTENT_TYPES.include?(detected) && detected == upload.content_type

    nil
  end

  def self.store!(record, upload)
    transaction do |transaction|
      blob = ActiveStorage::Blob.create_after_unfurling!(
        io: upload.tempfile, filename: upload.original_filename, content_type: upload.content_type, identify: false
      )
      storage_key = blob.key
      photo = record.create_photo!(storage_key: storage_key, image: blob)
      # S3 does not participate in the database transaction. Discard even a partially uploaded object.
      transaction.after_rollback { blob.service.delete(storage_key) }
      blob.upload_without_unfurling(upload.tempfile)
      photo
    end
  end

  private

  def image_matches_storage_key
    errors.add(:image, "の保存先が一致しません") unless image.attached? && image.blob.key == storage_key
  end
end
