require "digest"
require "net/http"

class PrivateStorageProbe
  class Failure < StandardError
  end

  SERVICE = "private_storage".freeze
  FIXTURE = Rails.root.join("script/fixtures/issue_36_equipment.png")
  KEY = "knowledgehub/verification/issue-36-equipment.png".freeze
  MARKER = "issue_36_storage_probe".freeze

  def run(arguments)
    require_private_service!

    case arguments
    in [ "upload" ]
      verify(upload, Digest::SHA256.file(FIXTURE).hexdigest)
    in [ "read", /\A[1-9][0-9]*\z/ => id, /\A[0-9a-f]{64}\z/ => sha256 ]
      verify(ActiveStorage::Blob.find(id), sha256)
    else
      raise Failure, "Usage: verify_private_storage.rb upload | read BLOB_ID SHA256"
    end
  end

  private

  def require_private_service!
    service = ActiveStorage::Blob.service
    return if Rails.env.production? && service.is_a?(ActiveStorage::Service::S3Service) &&
              service.name.to_s == SERVICE && !service.public?

    raise Failure, "The probe requires the private_storage S3 service in production."
  end

  def upload
    checksum = Digest::MD5.file(FIXTURE).base64digest
    blob = find_or_create_probe(checksum)
    require_probe!(blob)
    raise Failure, "The source image differs from the stored probe metadata." unless blob.checksum == checksum

    # Retrying a failed upload uses the same blob. Concurrent uploads of the probe serialize here.
    blob.with_lock do
      FIXTURE.open("rb") { |image| blob.upload(image, identify: false) } unless blob.service.exist?(blob.key)
    end
    blob
  end

  def find_or_create_probe(checksum)
    ActiveStorage::Blob.find_or_create_by!(key: KEY) do |blob|
      blob.assign_attributes(
        filename: FIXTURE.basename.to_s, content_type: "image/png", service_name: SERVICE,
        checksum: checksum, byte_size: FIXTURE.size, metadata: { MARKER => true }
      )
    end
  end

  def require_probe!(blob)
    return if blob.key == KEY && blob.service_name == SERVICE && blob.metadata[MARKER] == true

    raise Failure, "The blob does not belong to the Issue 36 storage probe."
  end

  def verify(blob, expected_sha256)
    require_probe!(blob)
    bytes = blob.download
    sha256 = Digest::SHA256.hexdigest(bytes)
    unless sha256 == expected_sha256 && bytes.bytesize == blob.byte_size
      raise Failure, "The downloaded image does not match the expected SHA-256 and byte count."
    end

    status = verify_unsigned_denial!(blob)
    puts "blob_id=#{blob.id} sha256=#{sha256} bytes=#{bytes.bytesize} unsigned_http_status=#{status}"
  end

  def verify_unsigned_denial!(blob)
    status = unsigned_http_status(unsigned_object_uri(blob))
    return status if [ 401, 403 ].include?(status)

    raise Failure, "The unsigned storage request returned HTTP #{status}. Expected HTTP 401 or 403."
  end

  def unsigned_object_uri(blob)
    uri = URI.parse(blob.service.bucket.object(blob.key).public_url)
    return uri if uri.is_a?(URI::HTTPS) && uri.userinfo.nil? && uri.query.nil? && uri.fragment.nil?

    raise Failure, "The storage URL is unsuitable for an unsigned request."
  end

  def unsigned_http_status(uri)
    Net::HTTP.start(uri.host, uri.port, nil, use_ssl: true, open_timeout: 5, read_timeout: 10) do |http|
      http.get(uri.request_uri).code.to_i
    end
  end
end

begin
  ActiveStorage.logger = nil
  PrivateStorageProbe.new.run(ARGV)
rescue PrivateStorageProbe::Failure => e
  abort e.message
rescue StandardError => e
  abort "The storage probe failed (#{e.class})."
end
