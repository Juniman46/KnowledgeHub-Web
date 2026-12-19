class TrialSamples
  OVERRIDES = JSON.parse(Rails.root.join("db/seeds/trial-overrides.json").read, symbolize_names: true).freeze
  private_constant :OVERRIDES

  def self.install!(team, membership)
    day = team.created_at.in_time_zone("Tokyo").to_date
    StudioSamples.new(team, posts: trial_posts, practice_member: membership).install! do |record, post|
      time = posting_time(day - post.fetch(:days_ago), post.fetch(:time_jst))
      apply_timeline(record, time, post[:entry_minutes])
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
    OVERRIDES.fetch(:initial_order).map do |item|
      apply_override(posts.fetch(item.fetch(:id))).merge(item.slice(:days_ago, :time_jst))
    end
  end

  def self.apply_override(post)
    case post.fetch(:id)
    when practice(:id)
      post.merge(practice: true, entry_minutes: practice(:entry_minutes))
    when ring_example.fetch(:id)
      post.merge(ring_discussion)
    else
      post
    end
  end

  def self.ring_discussion
    replies, progress, body = ring_example.values_at(:replies, :progress, :body)
    sources = replies.pluck(:parts) + [ progress ]
    texts = sources.map { |parts| parts.pluck(:text).join }
    { body: body, replies: replies.pluck(:name).zip(texts.first(replies.size)),
      progress: texts.last, summary: ring_summary(texts, sources) }
  end

  def self.ring_summary(texts, sources)
    result = ring_example.values_at(:visible_condition, :summary_result).join
    body = "【結果】\n#{result}\n\n【補足】\n#{ring_example.fetch(:supplement)}"
    parts = TextPolisher::SectionPlan.sources(texts).zip(sources).map do |source, configured|
      ring_evidence(source.fetch(:parts), configured)
    end
    { body: body, parts: parts }
  end

  def self.ring_evidence(parts, configured)
    raise ArgumentError, "体験サンプルの根拠と文の境界が異なります" unless parts.pluck(:text) == configured.pluck(:text)

    parts.zip(configured).filter_map { |part, sample| part.fetch(:part_index) if sample[:evidence] }
  end

  def self.posting_time(day, clock)
    hour, minute = clock.split(":").map(&:to_i)
    Time.find_zone!("Tokyo").local(day.year, day.month, day.day, hour, minute)
  end

  # Keep replies, the progress note and the outcome in the order they were saved.
  def self.apply_timeline(record, posted_at, entry_minutes)
    updated_at = posted_at
    record.record_entries.order(:id).each_with_index do |entry, index|
      elapsed = entry_minutes ? entry_minutes.fetch(index) : index
      updated_at = posted_at + elapsed.minutes
      entry.update_columns(published_at: updated_at, created_at: updated_at, updated_at: updated_at)
      entry.entry_versions.update_all(created_at: updated_at, updated_at: updated_at)
    end
    record.update_columns(created_at: posted_at, updated_at: updated_at)
  end
  private_class_method :trial_posts, :apply_override, :ring_discussion, :ring_summary, :ring_evidence,
                       :posting_time, :apply_timeline
end
