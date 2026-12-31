class User < ApplicationRecord
  MINIMUM_PASSWORD_LENGTH = 15
  SAMPLE_EMAIL_DOMAIN = "studio-sample.invalid".freeze

  has_secure_password reset_token: false
  belongs_to :registration_invitation, class_name: "TeamInvitation", optional: true
  has_many :auth_tokens, dependent: :delete_all
  has_many :memberships
  has_many :active_teams, -> { merge(Membership.active) }, through: :memberships, source: :team
  has_many :login_sessions, dependent: :delete_all
  has_one :trial_team, class_name: "Team", foreign_key: :trial_owner_id, inverse_of: :trial_owner

  scope :human, -> { where.not("users.email LIKE ?", "%@#{SAMPLE_EMAIL_DOMAIN}") }

  normalizes :display_name, with: lambda(&:strip)
  normalizes :email, with: ->(address) { address.strip.downcase }

  validates :display_name, :email, presence: true
  validates :email, format: { with: URI::MailTo::EMAIL_REGEXP }, length: { maximum: 254 },
                    uniqueness: true, allow_blank: true
  validates :password, length: { minimum: MINIMUM_PASSWORD_LENGTH }, allow_nil: true

  def normal_teams
    active_teams.merge(Team.normal)
  end

  def studio_sample?
    email.to_s.end_with?("@#{SAMPLE_EMAIL_DOMAIN}")
  end

  def available_personal_invitations
    PersonalInvitation.available.where(recipient: self)
  end

  def can_start_team?
    email_verified_at? && !studio_sample? && !normal_teams.exists? && !available_personal_invitations.exists?
  end

  def self.password_reset_delivery(email)
    return unless email.is_a?(String)

    address = normalize_value_for(:email, email)
    user = find_by(email: address)
    user&.with_lock do
      AuthToken.issue!(user, :password_reset) if user.email == address
    end
  end

  def confirmation_delivery
    with_lock { AuthToken.issue!(self, :email_confirmation) unless email_verified_at? }
  end

  def correct_unverified_email(address)
    with_lock do
      next if email_verified_at?

      self.email = address
      next unless save

      auth_tokens.active.where(purpose: :password_reset).update_all(used_at: Time.current) if saved_change_to_email?
      AuthToken.issue!(self, :email_confirmation)
    end
  end
end
