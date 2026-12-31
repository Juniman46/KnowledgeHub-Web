class InvitationCode < ApplicationRecord
  LIFETIMES = { "id" => 24.hours, "qr" => 10.minutes }.freeze
  ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789".freeze

  belongs_to :user

  scope :active, -> { where("expires_at > ?", Time.current) }

  def self.issue!(user, kind: "id", regenerate: false)
    kind = kind.to_s
    lifetime = LIFETIMES.fetch(kind)
    user.with_lock do
      next unless user.email_verified_at? && !user.studio_sample?

      existing = find_by(user:, kind:)
      next existing if !regenerate && existing&.fresh?

      # A new primary key also invalidates old confirmation forms.
      existing&.destroy!
      generate!(user, kind, lifetime)
    end
  end

  def self.generate!(user, kind, lifetime)
    code = new(user:, kind:, nonce: SecureRandom.hex(24), expires_at: lifetime.from_now)
    code.token_digest = Digest::SHA256.hexdigest(code.value)
    code.save!
    code
  end
  private_class_method :generate!

  def self.locate(raw)
    normalized = normalize_code(raw)
    return unless normalized

    code = active.find_by(token_digest: Digest::SHA256.hexdigest(normalized))
    code if code&.fresh? && code.user.email_verified_at? && !code.user.studio_sample?
  end

  def self.preview(raw, issuer)
    code = locate(raw)
    code if code && PersonalInvitation.invitable?(issuer, code.user)
  end

  def self.normalize_code(raw)
    return unless raw.is_a?(String) && raw.bytesize <= 80 && raw.valid_encoding?

    input = raw.encode("UTF-8").unicode_normalize(:nfkc).strip
    return input if input.match?(/\AKHQ-[0-9a-f]{32}\z/)

    id = input.upcase.delete(" -")
    return unless id.match?(/\AKH[A-HJ-NP-Z2-9]{12}\z/)

    "KH-#{id.delete_prefix('KH').scan(/.{4}/).join('-')}"
  rescue EncodingError
    nil
  end
  private_class_method :normalize_code

  # Derivation lets the owner redisplay a code across sessions without storing the code.
  def value
    bytes = signing_bytes
    return "KHQ-#{bytes.unpack1('H32')}" if kind == "qr"

    chars = bytes.bytes.first(12).map { |byte| ALPHABET[byte % 32] }
    "KH-#{chars.each_slice(4).map(&:join).join('-')}"
  end

  def fresh?
    expires_at.future? && token_digest == Digest::SHA256.hexdigest(value)
  end

  private

  def signing_bytes
    key = Rails.application.key_generator.generate_key("narehub/invitation-code/v1", 32)
    OpenSSL::HMAC.digest("SHA256", key, "#{user_id}:#{kind}:#{nonce}")
  end
end
