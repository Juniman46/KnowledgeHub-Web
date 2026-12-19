class StudioSamples
  PRIVATE_CATEGORIES = %w[スタジオ運営 レッスン].freeze
  POSTS = JSON.parse(Rails.root.join("db/seeds/studio_samples.json").read, symbolize_names: true).freeze

  def self.install!(team_id:, expected_name:)
    Team.transaction(requires_new: true) do
      team = Team.normal.lock.find_by!(id: team_id, name: expected_name)
      new(team).install!
    end
  end

  def self.key_prefix(team_id)
    "studio-sample:v1:#{team_id}:"
  end

  def self.key(team, id)
    "#{key_prefix(team.id)}#{id}"
  end

  def initialize(team, posts: POSTS, practice_member: nil)
    @team = team
    @posts = posts
    @practice_member = practice_member
    @members = {}
  end

  def install!
    keys = @posts.map { |post| key(post) }
    current = @team.records.where(submission_key: keys)
    return :already_installed if current.count == keys.size
    raise "サンプルが一部だけ登録されています" if Record.exists?(submission_key: keys)

    PRIVATE_CATEGORIES.each { |name| Category.find_or_create_by!(team: @team, name: name) }
    @posts.reverse_each do |post|
      record = publish(post)
      yield record, post if block_given?
    end
    :installed
  end

  private

  def key(post)
    self.class.key(@team, post.fetch(:id))
  end

  def member(name)
    @members[name] ||= create_member(name)
  end

  def create_member(name)
    user = User.create!(display_name: name, email: "#{SecureRandom.hex(20)}@#{User::SAMPLE_EMAIL_DOMAIN}",
                        password: SecureRandom.urlsafe_base64(32))
    @team.memberships.create!(user: user, role: "member", joined_at: Time.current)
  end

  def category_id(name)
    Category.find_by!(name: name, team_id: PRIVATE_CATEGORIES.include?(name) ? @team.id : nil).id
  end

  def publish(post)
    owner = post[:practice] ? @practice_member : member(post.fetch(:name))
    record = form_for(post).save!(owner)
    discussion(record, owner, post) if record.consultation?
    reactions(record.reload.outcome_entry, post[:likes])
    comments(record, post)
    record
  end

  def form_for(post)
    form = post.fetch(:type) == "共有" ? DirectShareForm : ConsultationForm
    fields = post.slice(:title, :body).merge(category_id: category_id(post.fetch(:category)), submission_key: key(post))
    form.new(fields)
  end

  def discussion(record, owner, post)
    Array(post[:replies]).each do |name, body|
      RecordEntry.publish!(record: record, membership: member(name), kind: "reply", body: body)
    end
    complete(record, owner, post) unless post[:type] == "相談中"
  end

  def complete(record, owner, post)
    proposal = sample_summary(record, owner, post) if post[:progress]
    review = OutcomeReplyReview.issue(record, owner, record.replies.reload.to_a)
    summary = post[:summary]
    result = record.complete_consultation!(membership: owner, body: summary&.fetch(:body) || post[:result],
                                           proposal: (proposal unless summary), reply_review: review)
    raise "サンプルの完結に失敗しました" unless result == :completed

    proposal.capture!(record.reload.outcome_entry) if summary
  end

  # Preserve the original speaker/version links using the normal formatter, without any external request.
  def sample_summary(record, owner, post)
    RecordEntry.publish!(record: record, membership: owner, kind: "progress", body: post.fetch(:progress))
    versions = OutcomeSource.options(record)
    fields = { proposed_texts: versions.map(&:body), lead_index: versions.size - 1, result_confirmed: true }
    fields[:parts] = post.dig(:summary, :parts) if post[:summary]
    OutcomeProposal.polished(record, owner, versions, fields, order: versions.each_index.to_a)
  end

  def comments(record, post)
    Array(post[:comments]).each do |name, body, likes|
      entry = RecordEntry.publish!(record: record, membership: member(name), kind: "addendum", body: body)
      reactions(entry, likes)
    end
  end

  def reactions(entry, likes)
    Array(likes).each { |name| HelpfulReaction.create!(record_entry: entry, membership: member(name)) }
  end
end
