class AuthToken < ApplicationRecord
  LIFETIMES = { email_confirmation: 24.hours, password_reset: 30.minutes }.freeze

  belongs_to :user

  scope :active, -> { where(used_at: nil, expires_at: Time.current..) }

  # Call while holding the user's row lock, so only the newest link is usable.
  def self.issue!(user, purpose)
    return if user.email.end_with?("@studio-sample.invalid")

    raw_token = SecureRandom.urlsafe_base64(32)
    user.auth_tokens.active.where(purpose:).update_all(used_at: Time.current)
    user.auth_tokens.create!(purpose:, token_digest: digest(raw_token), expires_at: LIFETIMES.fetch(purpose).from_now)
    [ user.email, raw_token ]
  end

  def self.locate(purpose, raw_token)
    return unless valid_format?(raw_token)

    active.find_by(purpose:, token_digest: digest(raw_token))
  end

  # A resend also marks the previous link as used. Only the latest one can show a receipt.
  def self.confirmed_email_user_id(raw_token)
    return unless valid_format?(raw_token)

    confirmations = where(purpose: :email_confirmation)
    link = confirmations.find_by(token_digest: digest(raw_token))
    return unless link&.used_at? && link.expires_at.future? && link.user.email_verified_at?
    return unless confirmations.where(user_id: link.user_id).maximum(:id) == link.id

    link.user_id
  end

  def self.valid_format?(raw_token)
    raw_token.is_a?(String) && raw_token.match?(/\A[A-Za-z0-9_-]{43}\z/)
  end
  private_class_method :valid_format?

  def self.digest(raw_token)
    Digest::SHA256.hexdigest(raw_token)
  end
  private_class_method :digest

  def consume
    user.with_lock do
      reload
      next false if used_at? || expires_at <= Time.current
      next false unless yield(user)

      update!(used_at: Time.current)
    end
  end
end
