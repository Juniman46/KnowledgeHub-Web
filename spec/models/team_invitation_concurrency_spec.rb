require "rails_helper"
require "timeout"

RSpec.describe TeamInvitation, "同時参加", type: :model do
  self.use_transactional_tests = false

  let(:team) { Team.create!(name: "並行処理テスト") }
  let(:users) { Array.new(3) { create(:user, email_verified_at: Time.current) } }

  after do
    described_class.where(team:).delete_all
    Membership.where(team:).delete_all
    team.destroy!
    User.where(id: users).delete_all
  end

  it "同じ招待を同時に承認しても参加できるのは1人だけ" do
    invitation = issue(users.first)
    results = race([ invitation, users.second ], [ invitation, users.third ])

    expect(results).to contain_exactly(:joined, :unavailable)
    expect(team.memberships.active.where(role: "member").count).to eq(1)
    expect(invitation.reload.accepted_at).to be_present
  end

  it "同じ人が別々の招待を同時に承認しても所属と使用済みの招待は各1件" do
    results = race([ issue(users.first), users.third ], [ issue(users.second), users.third ])

    expect(results).to contain_exactly(:joined, :already_member)
    expect(users.third.memberships.active.count).to eq(1)
    expect(described_class.available.where(team:).count).to eq(1)
  end

  def issue(user)
    issuer = Membership.create!(team:, user:, role: "representative", joined_at: Time.current)
    described_class.issue!(issuer).first
  end

  def race(*attempts)
    ready = Queue.new
    start = Queue.new
    threads = attempts.map do |invitation, user|
      Thread.new { accept_concurrently(invitation.id, user.id, ready, start) }
    end
    Timeout.timeout(10) { await_results(threads, ready, start) }
  ensure
    threads&.each { |thread| thread.kill.join if thread.alive? }
  end

  def await_results(threads, ready, start)
    connections = Array.new(threads.size) { ready.pop }
    expect(connections.uniq.size).to eq(threads.size)
    threads.size.times { start << true }
    threads.map(&:value)
  end

  def accept_concurrently(invitation_id, user_id, ready, start)
    described_class.connection_pool.with_connection do |connection|
      invitation = described_class.find(invitation_id)
      user = User.find(user_id)
      ready << connection.select_value("SELECT pg_backend_pid()")
      start.pop
      invitation.accept!(user)
    end
  end
end
