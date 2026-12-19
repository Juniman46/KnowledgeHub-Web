class TrialSamples
  OVERRIDES = JSON.parse(Rails.root.join("db/seeds/trial-overrides.json").read, symbolize_names: true).freeze
  private_constant :OVERRIDES

  def self.install!(team, membership)
    posts = trial_posts
    installation = StudioSamples.new(team, posts: posts, practice_member: membership).install!
    return unless installation == :installed

    day = team.created_at.in_time_zone("Tokyo").to_date
    OVERRIDES.fetch(:initial_order).each do |item|
      time = posting_time(day - item.fetch(:days_ago), item.fetch(:time_jst))
      apply_timeline(team.trial_sample(item.fetch(:id)), time)
    end
  end

  def self.illustration(record)
    OVERRIDES.fetch(:illustrations)[record.trial_sample_id&.to_sym]
  end

  def self.practice(key)
    OVERRIDES.fetch(:practice).fetch(key)
  end

  def self.ring_example
    OVERRIDES.fetch(:ring_example)
  end

  def self.trial_posts
    posts = (StudioSamples::POSTS + [ OVERRIDES.fetch(:additional_share) ]).index_by { |post| post.fetch(:id) }
    OVERRIDES.fetch(:initial_order).map { |item| apply_override(posts.fetch(item.fetch(:id))) }
  end

  def self.apply_override(post)
    case post.fetch(:id)
    when practice(:id)
      post.merge(practice: true)
    when ring_example.fetch(:id)
      post.merge(progress: ring_example.fetch(:progress), summary: ring_summary)
    else
      post
    end
  end

  def self.ring_summary
    result = ring_example.values_at(:visible_condition, :summary_result).join
    body = "【結果】\n#{result}\n\n【補足】\n#{ring_example.fetch(:supplement)}"
    { body: body, parts: [ [ 0 ], [ 0 ], [ 0 ], [ 0, 1 ] ] }
  end

  def self.posting_time(day, clock)
    hour, minute = clock.split(":").map(&:to_i)
    Time.find_zone!("Tokyo").local(day.year, day.month, day.day, hour, minute)
  end

  # Keep replies, the progress note and the outcome in the order they were saved.
  def self.apply_timeline(record, posted_at)
    updated_at = posted_at
    record.record_entries.order(:id).each_with_index do |entry, index|
      updated_at = posted_at + index.seconds
      entry.update_columns(published_at: updated_at, created_at: updated_at, updated_at: updated_at)
      entry.entry_versions.update_all(created_at: updated_at, updated_at: updated_at)
    end
    record.update_columns(created_at: posted_at, updated_at: updated_at)
  end
  private_class_method :trial_posts, :apply_override, :ring_summary, :posting_time, :apply_timeline
end
