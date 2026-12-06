class User < ApplicationRecord
  MINIMUM_PASSWORD_LENGTH = 15

  has_secure_password reset_token: false
  has_many :memberships
  has_many :active_teams, -> { merge(Membership.active) }, through: :memberships, source: :team
  has_many :login_sessions, dependent: :delete_all

  normalizes :display_name, with: lambda(&:strip)
  normalizes :email, with: ->(address) { address.strip.downcase }

  validates :display_name, :email, presence: true
  validates :email, format: { with: URI::MailTo::EMAIL_REGEXP }, length: { maximum: 254 },
                    uniqueness: true, allow_blank: true
  validates :password, length: { minimum: MINIMUM_PASSWORD_LENGTH }, allow_nil: true
end
