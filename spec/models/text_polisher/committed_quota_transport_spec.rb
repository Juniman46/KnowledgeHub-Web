require "rails_helper"
require "net/http"

RSpec.describe TextPolisher, "本番の送信を開始する前の確定済み利用枠", type: :model do
  self.use_transactional_tests = false
  include ActiveSupport::Testing::TimeHelpers

  let(:quota_date) { Date.new(2026, 12, 16) }
  let(:text) { "予備の端末を確認しました。" }
  let(:http) { instance_spy(Net::HTTP) }
  let!(:user) { create(:user) }
  let!(:teams) { [ Team.create!(name: "検証A"), Team.create!(name: "検証B") ] }
  let!(:memberships) do
    teams.map { |team| team.memberships.create!(user: user, role: "member", joined_at: Time.current) }
  end
  let(:settings) do
    {
      "TEXT_POLISHER_OPENAI_ENABLED" => "1",
      "TEXT_POLISHER_ALLOWED_TEAM_IDS" => teams.map(&:id).join(","),
      "OPENAI_API_KEY" => "fictional-key-for-transport-specs",
      "TEXT_POLISHER_DAILY_APP_LIMIT" => nil,
      "TEXT_POLISHER_DAILY_USER_LIMIT" => nil,
      "TEXT_POLISHER_MAX_INPUT_CHARACTERS" => nil
    }
  end

  around { |example| travel_to(Time.utc(2026, 12, 16, 0)) { example.run } }

  before do
    allow(Rails.env).to receive(:production?).and_return(true)
    lookup = receive(:[]).and_wrap_original { |read, key| settings.fetch(key) { read.call(key) } }
    settings_fetch = receive(:fetch).and_wrap_original do |read, key, *args|
      settings.fetch(key) { read.call(key, *args) }
    end
    allow(ENV).to lookup
    allow(ENV).to settings_fetch
    allow(Net::HTTP).to receive(:new).with("api.openai.com", 443, nil).and_return(http)
  end

  after do
    TextPolisher::DailyQuota.where(quota_date: quota_date).delete_all
    memberships.each(&:destroy!)
    teams.each(&:destroy!)
    user.destroy!
  end

  it "模擬HTTPの開始時に別接続から両枠を読み取ってロックでき、その後のロールバックでも枠は残る" do
    pool = TextPolisher::DailyQuota.connection_pool
    pool.with_connection do |sender|
      sender_pid = sender.select_value("SELECT pg_backend_pid()")
      allow(http).to receive(:request) do
        observer_pid, locked_counts = committed_rows_from_other_connection
        expect(observer_pid).not_to eq(sender_pid)
        expect(locked_counts).to eq(reserved(1))
        fixed_response
      end

      expect(generate).to eq([ "■ 試したこと\n#{text}" ])
    end
    TextPolisher::DailyQuota.transaction do
      rows.update_all(attempts: 7)
      raise ActiveRecord::Rollback
    end

    expect(counts).to eq(reserved(1))
    expect(http).to have_received(:request).once
  end

  it "同じ利用者が別の許可チームから操作しても日次の利用者枠を共有する" do
    settings["TEXT_POLISHER_DAILY_USER_LIMIT"] = "1"
    allow(http).to receive(:request).and_return(fixed_response)

    generate
    expect { generate(memberships.last) }.to raise_error(TextPolisher::DailyLimitExceeded)

    expect(counts).to eq(reserved(1))
    expect(http).to have_received(:request).once
  end

  it "コミットがDBで成功しても応答の成否が不明になれば模擬HTTPを開始しない" do
    TextPolisher::DailyQuota.connection_pool.with_connection do |connection|
      RSpec::Mocks.with_temporary_scope do
        expect(connection).to receive(:commit_db_transaction).once.and_wrap_original do |commit|
          commit.call
          raise ActiveRecord::ConnectionFailed, "fictional lost commit acknowledgement"
        end

        expect { generate }.to raise_error(TextPolisher::Unavailable) { |error| expect(error.cause).to be_nil }
      end
    end

    expect(http).not_to have_received(:request)
    expect(counts).to eq(reserved(1))
  end

  it "HTTP 429とタイムアウトでも確定した枠を戻さず、再送しない" do
    attempts = 0
    allow(http).to receive(:request) do
      attempts += 1
      expect(counts).to eq(reserved(attempts))
      raise Net::ReadTimeout if attempts == 2

      Net::HTTPTooManyRequests.new("1.1", "429", "Too Many Requests")
    end

    expect { generate }.to raise_error(TextPolisher::QuotaExceeded)
    expect { generate }.to raise_error(TextPolisher::Timeout)
    expect(counts).to eq(reserved(2))
    expect(http).to have_received(:request).twice
  end

  def generate(membership = memberships.first)
    described_class.generate(texts: [ text ], membership: membership)
  end

  def committed_rows_from_other_connection
    observer = Thread.new do
      TextPolisher::DailyQuota.connection_pool.with_connection do |connection|
        connection.transaction do
          [ connection.select_value("SELECT pg_backend_pid()"), counts(rows.lock("FOR UPDATE NOWAIT")) ]
        end
      end
    end
    Timeout.timeout(5) { observer.value }
  ensure
    observer&.kill&.join
  end

  def rows
    TextPolisher::DailyQuota.where(quota_date: quota_date).order(:scope, :subject_id)
  end

  def counts(relation = rows)
    relation.pluck(:scope, :subject_id, :attempts)
  end

  def reserved(attempts)
    [ [ "app", 0, attempts ], [ "user", user.id, attempts ] ]
  end

  def fixed_response
    items = [ { source_index: 0, parts: [ { part_index: 0, headings: [ "tried" ] } ] } ]
    content = [ { type: "output_text", text: { items: items }.to_json } ]
    payload = { status: "completed", output: [ { type: "message", role: "assistant", content: content } ] }
    Net::HTTPOK.new("1.1", "200", "OK").tap { |reply| allow(reply).to receive(:body).and_return(payload.to_json) }
  end
end
