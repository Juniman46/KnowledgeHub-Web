require "rails_helper"
require "open3"

RSpec.describe TextPolisher::DailyQuota, type: :model do
  self.use_transactional_tests = false

  let(:quota_time) { Time.utc(2026, 12, 14, 14, 59, 59) }
  let(:quota_date) { Date.new(2026, 12, 14) }
  let(:settings) do
    {
      "TEXT_POLISHER_DAILY_USER_LIMIT" => nil,
      "TEXT_POLISHER_DAILY_APP_LIMIT" => nil
    }
  end

  let(:child_program) do
    <<~RUBY
      abort "test environment required" unless Rails.env.test?
      begin
        TextPolisher::DailyQuota.reserve!(user_id: 1, now: Time.at(Integer(ARGV.fetch(0))))
        puts "pg-quota:accepted"
      rescue TextPolisher::DailyLimitExceeded
        puts "pg-quota:rejected"
      end
    RUBY
  end

  before do
    allow(ENV).to receive(:fetch).and_call_original
    settings.each_key do |key|
      allow(ENV).to(receive(:fetch).with(key, nil) { settings.fetch(key) })
    end
  end

  after { described_class.where(quota_date: (quota_date - 9)..(quota_date + 1)).delete_all }

  it "設定確認のためにはDBに接続しない" do
    RSpec::Mocks.with_temporary_scope do
      expect(described_class).not_to receive(:connection_pool)

      expect(described_class).to be_configured
    end
  end

  %w[TEXT_POLISHER_DAILY_USER_LIMIT TEXT_POLISHER_DAILY_APP_LIMIT].each do |key|
    it "#{key}が空文字、ゼロ、負数、小数、数値以外の場合に利用しない" do
      [ "", "0", "-1", "1.5", "無制限" ].each do |value|
        settings[key] = value

        expect(described_class).not_to be_configured
        expect { reserve(1) }.to raise_error(TextPolisher::Unavailable)
      end
    end
  end

  it "直接INSERTでも重複・負の回数・不正な枠と対象IDの組み合わせを拒否する" do
    app = { quota_date: quota_date, scope: "app", subject_id: 0, attempts: 0 }
    described_class.insert_all!([ app ])

    expect { described_class.insert_all!([ app ]) }.to raise_error(ActiveRecord::RecordNotUnique)
    invalid_rows = [
      app.merge(quota_date: quota_date + 1, attempts: -1),
      app.merge(subject_id: 1),
      app.merge(scope: "user")
    ]
    invalid_rows.each do |row|
      expect { described_class.insert_all!([ row ]) }.to raise_error(ActiveRecord::StatementInvalid)
    end
    expect(counts).to eq([ [ "app", 0, 0 ] ])
  end

  it "同じ利用者の9回目と10回目を計上し、11回目は全体枠も増やさない" do
    8.times { reserve(1) }

    reserve(1)
    expect(counts).to eq([ [ "app", 0, 9 ], [ "user", 1, 9 ] ])
    reserve(1)
    expect(counts).to eq([ [ "app", 0, 10 ], [ "user", 1, 10 ] ])
    expect { reserve(1) }.to raise_error(TextPolisher::DailyLimitExceeded)
    expect(counts).to eq([ [ "app", 0, 10 ], [ "user", 1, 10 ] ])
  end

  it "全体の99回目と100回目を計上し、101回目は利用者枠も作成・加算しない" do
    98.times { |index| reserve(index + 1) }

    reserve(99)
    expect(counts).to include([ "app", 0, 99 ], [ "user", 99, 1 ])
    reserve(100)
    expect(counts).to include([ "app", 0, 100 ], [ "user", 100, 1 ])
    used = counts
    expect { reserve(101) }.to raise_error(TextPolisher::DailyLimitExceeded)
    expect { reserve(100) }.to raise_error(TextPolisher::DailyLimitExceeded)
    expect(counts).to eq(used)
  end

  it "日本時間23時59分59秒から0時0分0秒で両方の日付行を切り替える" do
    settings["TEXT_POLISHER_DAILY_APP_LIMIT"] = "1"
    settings["TEXT_POLISHER_DAILY_USER_LIMIT"] = "1"
    reserve(1)
    expect { reserve(1) }.to raise_error(TextPolisher::DailyLimitExceeded)

    described_class.reserve!(user_id: 1, now: quota_time + 1)

    expect(counts).to eq([ [ "app", 0, 1 ], [ "user", 1, 1 ] ])
    expect(counts(quota_date + 1)).to eq(counts)
  end

  it "先に始めた外側のトランザクションには確保処理を含めない" do
    described_class.transaction do
      expect { reserve(1) }.to raise_error(TextPolisher::Unavailable)
    end

    expect(counts).to be_empty
  end

  it "Railsの管理外で開始したPostgreSQLトランザクションも拒否する" do
    described_class.connection_pool.with_connection do |connection|
      raw = connection.raw_connection
      raw.exec("BEGIN")
      expect(connection).not_to be_transaction_open

      expect { reserve(1) }.to raise_error(TextPolisher::Unavailable)
    ensure
      raw.exec("ROLLBACK") if raw && raw.transaction_status != PG::PQTRANS_IDLE
    end

    expect(counts).to be_empty
  end

  it "利用者行の更新に失敗した場合に先に進んだ全体行の更新をロールバックする" do
    allow_any_instance_of(described_class).to receive(:update!).and_wrap_original do |update, *args, **kwargs|
      if update.receiver.scope == "user"
        expect(counts).to include([ "app", 0, 1 ])
        raise ActiveRecord::StatementInvalid, "fictional second row write failure"
      end

      update.call(*args, **kwargs)
    end

    expect { reserve(1) }.to raise_error(TextPolisher::Unavailable)
    expect(counts).to be_empty
  end

  it "DB接続の確保に失敗すると詳細情報を示さず送信不可にする" do
    RSpec::Mocks.with_temporary_scope do
      allow(described_class).to receive(:connection_pool).and_raise(
        ActiveRecord::ConnectionNotEstablished, "fictional database detail"
      )

      expect { reserve(1) }.to raise_error(TextPolisher::Unavailable) do |error|
        expect(error.message).to eq(TextPolisher::Unavailable::MESSAGE)
        expect(error.cause).to be_nil
      end
    end
    expect(counts).to be_empty
  end

  it "別接続が全体の行をロックしたままの場合に制限時間で確保を諦める" do
    reserve(1)

    described_class.transaction do
      described_class.lock.find_by!(quota_date: quota_date, scope: "app", subject_id: 0)
      blocked = Thread.new do
        reserve(2)
      rescue TextPolisher::Unavailable
        :unavailable
      end
      expect(Timeout.timeout(8) { blocked.value }).to eq(:unavailable)
    ensure
      blocked&.kill&.join
    end

    expect(counts).to eq([ [ "app", 0, 1 ], [ "user", 1, 1 ] ])
  end

  it "同じ利用者の全体行と利用者行を同時に初回作成しても重複や加算漏れがない" do
    expect(race_reservations(1, 1)).to contain_exactly(:accepted, :accepted)
    expect(counts).to eq([ [ "app", 0, 2 ], [ "user", 1, 2 ] ])
  end

  it "同じ利用者の最後の1枠を競合させて片方だけを加算する" do
    9.times { reserve(1) }

    expect(race_reservations(1, 1)).to contain_exactly(:accepted, :rejected)
    expect(counts).to eq([ [ "app", 0, 10 ], [ "user", 1, 10 ] ])
  end

  it "異なる利用者の最後の全体1枠を競合させて片方だけを加算する" do
    settings["TEXT_POLISHER_DAILY_APP_LIMIT"] = "2"
    reserve(1)

    expect(race_reservations(2, 3)).to contain_exactly(:accepted, :rejected)
    result = counts
    expect(result.size).to eq(3)
    expect(result.first(2)).to eq([ [ "app", 0, 2 ], [ "user", 1, 1 ] ])
    expect(result.last).to(satisfy { |scope, id, attempts| scope == "user" && [ 2, 3 ].include?(id) && attempts == 1 })
  end

  it "別々のRailsプロセスから同じDBの確保済み枠を参照する" do
    first = reserve_in_child
    second = reserve_in_child

    expect(first).to include("pg-quota:accepted")
    expect(second).to include("pg-quota:rejected")
    expect(counts).to eq([ [ "app", 0, 1 ], [ "user", 1, 1 ] ])
  end

  it "JSTの当日と過去7日を残し、古い行が1バッチを超えても掃除する" do
    rows = (1..101).map { |id| { quota_date: quota_date - 8, scope: "user", subject_id: id, attempts: 1 } }
    rows.concat((0..7).map { |days| { quota_date: quota_date - days, scope: "app", subject_id: 0, attempts: 1 } })
    described_class.insert_all!(rows)

    expect(described_class.prune!(now: quota_time)).to eq(101)
    expect(described_class.where(quota_date: quota_date - 8)).to be_empty
    expect(described_class.where(quota_date: (quota_date - 7)..quota_date).count).to eq(8)
  end

  def reserve(id)
    described_class.reserve!(user_id: id, now: quota_time)
  end

  def counts(date = quota_date)
    described_class.where(quota_date: date).order(:scope, :subject_id).pluck(:scope, :subject_id, :attempts)
  end

  def race_reservations(*ids)
    ready = Queue.new
    start = Queue.new
    threads = ids.map { |id| Thread.new { reserve_concurrently(id, ready, start) } }
    await_reservations(threads, ready, start)
  ensure
    threads&.each { |thread| thread.kill.join if thread.alive? }
  end

  def await_reservations(threads, ready, start)
    Timeout.timeout(10) do
      pids = Array.new(threads.size) { ready.pop }
      expect(pids.uniq.size).to eq(threads.size)
      threads.size.times { start << true }
      threads.map(&:value)
    end
  end

  def reserve_concurrently(id, ready, start)
    described_class.connection_pool.with_connection do |connection|
      ready << connection.select_value("SELECT pg_backend_pid()")
      start.pop
      reserve(id)
    end
    :accepted
  rescue TextPolisher::DailyLimitExceeded
    :rejected
  end

  def reserve_in_child
    env = { "RAILS_ENV" => "test", "TEXT_POLISHER_DAILY_APP_LIMIT" => "1", "TEXT_POLISHER_DAILY_USER_LIMIT" => "1" }
    command = [ RbConfig.ruby, "bin/rails", "runner", child_program, quota_time.to_i.to_s ]
    result, _diagnostic, status = Open3.capture3(env, *command)
    expect(status).to be_success
    result
  end
end
