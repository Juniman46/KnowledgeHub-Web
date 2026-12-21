class Team < ApplicationRecord
  belongs_to :trial_owner, class_name: "User", inverse_of: :trial_team, optional: true
  has_many :memberships
  has_many :records, -> { where.not(status: "withdrawn") }

  scope :normal, -> { where(trial_owner_id: nil) }

  validates :name, presence: true

  def trial?
    trial_owner_id.present?
  end

  def remember_trial_terminology!
    self.class.where(id:, trial_terminology_explained_at: nil).update_all(trial_terminology_explained_at: Time.current)
  end

  def trial_sample(id)
    records.find_by(submission_key: StudioSamples.key(self, id)) if trial?
  end
end
