class TextPolisher
  class DailyQuota < ApplicationRecord
    self.table_name = "text_polisher_daily_quotas"

    LOCK_TIMEOUT = "1s".freeze
    STATEMENT_TIMEOUT = "3s".freeze
    MAX_SUBJECT_ID = (2**63) - 1
    RETENTION_DAYS = 7
    CLEANUP_BATCH_SIZE = 100
    Limits = Data.define(:app, :user)
    private_constant :LOCK_TIMEOUT, :STATEMENT_TIMEOUT, :MAX_SUBJECT_ID, :RETENTION_DAYS, :CLEANUP_BATCH_SIZE, :Limits

    def self.configured?
      !limits.nil?
    end

    def self.reserve!(user_id:, now: Time.current)
      maximum = limits
      raise Unavailable unless maximum && user_id.is_a?(Integer) && user_id.between?(1, MAX_SUBJECT_ID)

      date = quota_date(now)
      result = with_committed_transaction { reserve_both!(date, user_id, maximum) }
      raise Unavailable unless result == :reserved
    end

    def self.prune!(now: Time.current)
      cutoff = quota_date(now) - RETENTION_DAYS
      removed = 0
      loop do
        deleted = with_committed_transaction do
          where(quota_date: ...cutoff).order(*primary_key).limit(CLEANUP_BATCH_SIZE).delete_all
        end
        removed += deleted
        return removed if deleted < CLEANUP_BATCH_SIZE
      end
    end

    def self.limits
      app = read_limit(ENV.fetch("TEXT_POLISHER_DAILY_APP_LIMIT", nil), 100)
      user = read_limit(ENV.fetch("TEXT_POLISHER_DAILY_USER_LIMIT", nil), 10)
      Limits.new(app: app, user: user) if app && user
    end

    def self.read_limit(value, default)
      return default if value.nil?

      value.to_i if value.match?(/\A[1-9][0-9]{0,8}\z/)
    end

    def self.quota_date(time)
      time.in_time_zone("Tokyo").to_date
    end

    def self.with_committed_transaction(&)
      connection_pool.with_connection(prevent_permanent_checkout: true) do |connection|
        ensure_idle!(connection)
        result = connection.transaction { with_transaction_settings(connection, &) }
        ensure_idle!(connection)
        result
      end
    rescue ActiveRecord::ActiveRecordError, PG::Error
      raise Unavailable, cause: nil
    end

    def self.ensure_idle!(connection)
      # A savepoint would leave both updates and row locks in the caller's transaction.
      idle = !connection.transaction_open? && connection.raw_connection.transaction_status == PG::PQTRANS_IDLE
      raise Unavailable unless idle
    end

    def self.with_transaction_settings(connection)
      connection.execute("SET LOCAL lock_timeout = '#{LOCK_TIMEOUT}'")
      connection.execute("SET LOCAL statement_timeout = '#{STATEMENT_TIMEOUT}'")
      connection.execute("SET LOCAL synchronous_commit = on")
      yield
    end

    def self.reserve_both!(date, user_id, maximum)
      app = lock_counter(date, "app", 0)
      raise DailyLimitExceeded if app.attempts >= maximum.app

      user = lock_counter(date, "user", user_id)
      raise DailyLimitExceeded if user.attempts >= maximum.user

      app.update!(attempts: app.attempts + 1)
      user.update!(attempts: user.attempts + 1)
      :reserved
    end

    def self.lock_counter(date, scope, subject_id)
      key = { quota_date: date, scope: scope, subject_id: subject_id }
      insert_all([ key ], returning: false)
      lock.find_by!(key)
    end

    private_class_method :limits, :read_limit, :quota_date, :with_committed_transaction, :ensure_idle!,
                         :with_transaction_settings, :reserve_both!, :lock_counter
  end
end
