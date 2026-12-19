class PersonalInvitation < ApplicationRecord
  LIFETIME = 7.days

  belongs_to :team
  belongs_to :issuer, class_name: "Membership"
  belongs_to :recipient, class_name: "User"

  scope :unresolved, -> { where(accepted_at: nil, declined_at: nil, revoked_at: nil) }
  scope :available, lambda {
    unresolved.joins(:issuer).merge(representatives)
              .where(team_id: Team.normal.select(:id))
              .where("memberships.team_id = personal_invitations.team_id")
              .where("personal_invitations.expires_at > ?", Time.current)
              .where(recipient_id: verified_users)
              .where.not(recipient_id: joined_users)
  }

  def self.verified_users
    User.human.where.not(email_verified_at: nil).select(:id)
  end

  def self.representatives
    Membership.active.where(role: "representative", user_id: verified_users)
  end

  # Joining through a legacy link also supersedes this invitation, even after leaving.
  def self.joined_users
    Membership.where("memberships.team_id = personal_invitations.team_id")
              .where("memberships.left_at IS NULL OR memberships.joined_at >= personal_invitations.created_at")
              .select(:user_id)
  end

  def self.representative(actor, team_id, lock:)
    return unless actor

    representatives.where(team_id: Team.normal.select(:id)).lock(lock)
                   .find_by(id: actor.id, user_id: actor.user_id, team_id:)
  end

  def self.invitable?(issuer, recipient, lock: false)
    return false unless issuer && recipient&.email_verified_at? && !recipient.studio_sample?
    return false unless representative(issuer, issuer.team_id, lock:)
    return false if recipient.memberships.active.exists?(team_id: issuer.team_id)

    !available.exists?(team_id: issuer.team_id, recipient_id: recipient.id)
  end

  def self.issue!(issuer, code)
    return unless code

    transaction do
      # Use the same user lock for replacement, redemption of either code and acceptance.
      recipient = User.lock.find_by(id: code.user_id)
      next unless invitable?(issuer, recipient, lock: true)
      next unless InvitationCode.find_by(id: code.id, user_id: recipient.id)&.fresh?

      deliver_to!(issuer, recipient)
    end
  end

  def self.deliver_to!(issuer, recipient)
    # Retire expired or otherwise ineligible rows before inserting under the unique index.
    unresolved.where(team_id: issuer.team_id, recipient:).update_all(revoked_at: Time.current)
    invitation = create!(team_id: issuer.team_id, issuer:, recipient:, expires_at: LIFETIME.from_now)
    InvitationCode.where(user: recipient).delete_all
    invitation
  end
  private_class_method :deliver_to!

  def accept!(user)
    joined = resolve do |target|
      next false unless user == target

      now = Time.current
      Membership.create!(user: target, team_id:, role: "member", joined_at: now)
      update!(accepted_at: now)
    end
    joined ? :joined : :unavailable
  end

  def decline!(user)
    resolve { |target| user == target && update!(declined_at: Time.current) }
  end

  def revoke!(actor)
    return false unless actor

    resolve(actor) { update!(revoked_at: Time.current) }
  end

  private

  def resolve(actor = nil)
    self.class.transaction(requires_new: true) do
      target = User.lock.find_by(id: recipient_id)
      lock!
      next false unless target && target.id == recipient_id
      next false unless actionable?(actor || issuer)

      yield(target)
    end
  end

  def actionable?(actor)
    self.class.representative(actor, team_id, lock: true) && self.class.available.exists?(id:)
  end
end
