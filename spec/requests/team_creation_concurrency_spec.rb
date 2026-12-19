require "rails_helper"
require "timeout"

RSpec.describe "通常チームの同時作成", type: :request do
  self.use_transactional_tests = false

  it "同じ利用者が別々のセッションで同時に作成しても新規チームは一つだけ" do
    user = create(:user, email_verified_at: Time.current)
    ready = Queue.new
    start = Queue.new
    threads = Array.new(2) { sign_in(user) }.map do |browser|
      Thread.new { create_concurrently(browser, user, ready, start) }
    end

    paths = Timeout.timeout(10) do
      expect(Array.new(2) { ready.pop }.uniq.size).to eq(2)
      2.times { start << true }
      threads.map(&:value)
    end
    expect(paths).to contain_exactly(account_path, team_welcome_path(user.memberships.sole.team))
  ensure
    threads&.each { |thread| thread.kill.join if thread.alive? }
    if user
      team_ids = user.memberships.pluck(:team_id)
      Membership.where(user:).delete_all
      Team.where(id: team_ids).delete_all
      user.destroy!
    end
  end

  def sign_in(user)
    open_session.tap do |browser|
      browser.post session_path, params: { email: user.email, password: user.password }
    end
  end

  def create_concurrently(browser, user, ready, start)
    Team.connection_pool.with_connection do |connection|
      ready << connection.select_value("SELECT pg_backend_pid()")
      start.pop
      browser.post teams_path, params: { user_id: user.id, team: { name: "作成競合テスト" } }
      URI.parse(browser.response.location).path
    end
  end
end
