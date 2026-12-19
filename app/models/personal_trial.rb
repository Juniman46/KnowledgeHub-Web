class PersonalTrial
  def self.start!(user)
    user.with_lock(requires_new: true) do
      next unless user.email_verified_at? && !user.studio_sample?
      next user.trial_team if user.trial_team
      next unless user.can_start_team?

      provision(user)
    end
  end

  def self.provision(user)
    team = user.create_trial_team!(name: "体験チーム")
    membership = team.memberships.create!(user: user, role: "member", joined_at: Time.current,
                                          welcome_seen_at: Time.current)
    TrialSamples.install!(team, membership)
    team
  end
  private_class_method :provision
end
