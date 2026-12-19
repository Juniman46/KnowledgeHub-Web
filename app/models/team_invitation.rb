class TeamInvitation < ApplicationRecord
  LIFETIME = 7.days

  belongs_to :team
  belongs_to :issuer, class_name: "Membership"

  scope :available, lambda {
    joins(:issuer).merge(Membership.active.where(role: "representative", user_id: User.human.select(:id)))
                  .where(team_id: Team.normal.select(:id))
                  .where("memberships.team_id = team_invitations.team_id")
                  .where(accepted_at: nil, revoked_at: nil)
                  .where("expires_at > ?", Time.current)
  }

  def self.issue!(issuer)
    transaction do
      next unless lock_representative(issuer, issuer.team_id)

      raw_token = SecureRandom.urlsafe_base64(32)
      invitation = create!(team_id: issuer.team_id, issuer:, token_digest: Digest::SHA256.hexdigest(raw_token),
                           expires_at: LIFETIME.from_now)
      [ invitation, raw_token ]
    end
  end

  def self.locate(raw_token)
    return unless raw_token.is_a?(String) && raw_token.match?(/\A[A-Za-z0-9_-]{43}\z/)

    available.find_by(token_digest: Digest::SHA256.hexdigest(raw_token))
  end

  def self.lock_representative(actor, team_id)
    Membership.active.where(team_id: Team.normal.select(:id), user_id: User.human.select(:id))
              .lock.find_by(id: actor.id, team_id:, user_id: actor.user_id, role: "representative")
  end

  def revoke!(actor)
    with_lock do
      next false unless self.class.lock_representative(actor, team_id) && available?

      update!(revoked_at: Time.current)
    end
  end

  def accept!(user)
    with_lock(requires_new: true) do
      next :unavailable unless eligible?(user)
      next :already_member if member?(user)

      join!(user)
    end
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
    raise unless member?(user)

    :already_member
  end

  private

  def eligible?(user)
    # Serialize different invitations for the same user and recheck permissions after waiting for locks.
    return false unless user&.lock!&.email_verified_at? && !user.studio_sample?

    issuer.lock!
    available?
  end

  def available?
    self.class.available.exists?(id:)
  end

  def join!(user)
    now = Time.current
    Membership.create!(user:, team_id:, role: "member", joined_at: now)
    update!(accepted_at: now)
    :joined
  end

  def member?(user)
    user.memberships.active.exists?(team_id:)
  end
end
