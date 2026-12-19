require "rails_helper"
require "timeout"

RSpec.describe PersonalTrial, "同時の体験開始", type: :model do
  self.use_transactional_tests = false

  let(:owner) { create(:user, email_verified_at: Time.current) }

  before do
    %w[設備・備品 お客様対応].each { |name| Category.find_or_create_by!(team_id: nil, name: name) }
  end

  after do
    trial = owner.reload.trial_team
    remove_trial(trial) if trial
    owner.destroy!
  end

  it "別々のDB接続から同時に開始してもチーム、所属、サンプルは1組だけになる" do
    ids = simultaneously_start(owner.id)
    trial = owner.reload.trial_team
    expect(ids).to eq([ trial.id, trial.id ])
    expect(Team.where(trial_owner: owner).count).to eq(1)
    expect(trial.memberships.count).to eq(7)
    expect(trial.records.count).to eq(9)
    expect { Team.create!(name: "重複", trial_owner: owner) }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  def simultaneously_start(owner_id)
    ready = Queue.new
    start = Queue.new
    threads = Array.new(2) { Thread.new { start_on_connection(owner_id, ready, start) } }
    Timeout.timeout(15) { await_starts(threads, ready, start) }
  ensure
    threads&.each { |thread| thread.kill.join if thread.alive? }
  end

  def await_starts(threads, ready, start)
    connections = Array.new(threads.length) { ready.pop }
    expect(connections.uniq.size).to eq(threads.length)
    threads.length.times { start << true }
    threads.map(&:value)
  end

  def start_on_connection(owner_id, ready, start)
    User.connection_pool.with_connection do |connection|
      owner = User.find(owner_id)
      ready << connection.select_value("SELECT pg_backend_pid()")
      start.pop
      described_class.start!(owner).id
    end
  end

  def remove_trial(trial)
    records = Record.where(team: trial)
    entries = RecordEntry.where(record: records)
    HelpfulReaction.where(record_entry: entries).delete_all
    OutcomeSource.where(outcome: entries).delete_all
    EntryVersion.where(entry: entries).delete_all
    entries.delete_all
    RecordCategory.where(record: records).delete_all
    records.delete_all
    remove_members(trial)
  end

  def remove_members(trial)
    fictional_users = trial.memberships.where.not(user: owner).pluck(:user_id)
    Membership.where(team: trial).delete_all
    Category.where(team: trial).delete_all
    trial.destroy!
    User.where(id: fictional_users).delete_all
  end
end
