class TextPolisher
  class Settings
    DEFAULT_INPUT_CHARACTERS = 2_000
    MAX_TEAM_ID = (2**63) - 1
    private_constant :DEFAULT_INPUT_CHARACTERS, :MAX_TEAM_ID

    def self.api_key_for(membership)
      return unless transport_allowed?(membership)

      key = ENV["OPENAI_API_KEY"].to_s.strip
      key if key.match?(/\A[!-~]+\z/)
    end

    def self.max_input_characters
      value = ENV.fetch("TEXT_POLISHER_MAX_INPUT_CHARACTERS", nil)
      return DEFAULT_INPUT_CHARACTERS if value.nil?

      value.to_i if value.match?(/\A[1-9][0-9]{0,8}\z/)
    end

    def self.production_allowed?(membership)
      Rails.env.production? && membership&.persisted? && !membership.left_at? &&
        allowed_team_ids.include?(membership.team_id) && DailyQuota.configured?
    end

    def self.transport_allowed?(membership)
      ENV["TEXT_POLISHER_OPENAI_ENABLED"] == "1" && max_input_characters && !membership&.team&.trial? &&
        (Rails.env.development? || production_allowed?(membership))
    end

    def self.allowed_team_ids
      ids = ENV["TEXT_POLISHER_ALLOWED_TEAM_IDS"].to_s.split(",", -1).map do |entry|
        value = entry.strip
        value.to_i if value.match?(/\A[1-9][0-9]{0,18}\z/)
      end
      return [] if ids.any? { |id| id.nil? || id > MAX_TEAM_ID }

      ids
    end
    private_class_method :transport_allowed?, :production_allowed?, :allowed_team_ids
  end
end
