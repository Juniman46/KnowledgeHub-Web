require "timeout"
require "socket"

class TextPolisher
  class Error < StandardError
    MESSAGE = "掲載案を作れませんでした。入力した原文で保存できます。".freeze

    def message
      self.class::MESSAGE
    end
  end

  class Unavailable < Error
    MESSAGE = "「整う」は現在利用できません。入力した原文で保存できます。".freeze
  end

  class Timeout < Error
    MESSAGE = "掲載案の作成が時間内に完了しませんでした。入力した原文で保存できます。".freeze
  end

  class QuotaExceeded < Error
    MESSAGE = "「整う」の利用上限に達しました。入力した原文で保存できます。".freeze
  end

  class ConnectionFailed < Error
    MESSAGE = "掲載案を作成するサービスと通信できませんでした。入力した原文で保存できます。".freeze
  end

  class InvalidInput < Error
    MESSAGE = "掲載案に使う本文を入力するか、選択してください。".freeze
  end

  class DailyLimitExceeded < Error
    MESSAGE = "本日の利用上限に達しました。入力した文章はそのまま保存できます。".freeze
  end

  class InputTooLong < Error
    def initialize(limit)
      super()
      @limit = limit
    end

    def message
      limit = ActiveSupport::NumberHelper.number_to_delimited(@limit, delimiter: ",")
      "「整う」で使用できる文章は合計#{limit}文字までです。文章を短くするか、原文のまま保存してください。"
    end
  end

  class << self
    def available_for?(membership, consultation: false)
      Settings.api_key_for(membership).present? && PolishingPrompt.read(consultation: consultation).present?
    end

    def adapter(membership = nil, consultation: nil)
      api_key = Settings.api_key_for(membership)
      return unless api_key

      before_send = -> { authorize_send!(membership, consultation) } if consultation || Rails.env.production?
      OpenAiResponses.new(api_key: api_key, before_send: before_send, consultation: consultation)
    end

    def suggest_consultation(membership:, body:)
      raise InvalidInput unless text_list?([ body ])

      check_input_length!([ body ])
      provider = adapter(membership, consultation: ConsultationDraft.new(membership))
      raise Unavailable unless provider

      call_adapter { provider.draft(body: body.dup) }
    end

    def generate(texts:, membership: nil, consultation: nil)
      result = request_plan(texts, membership, consultation)
      result.is_a?(SectionPlan) ? result.render(texts) : result
    end

    def review(texts:, membership: nil, consultation: nil)
      result = request_plan(texts, membership, consultation)
      return Review.new(result.review(texts)) if result.is_a?(SectionPlan)

      Review.new(texts.zip(result).map do |original, text|
        [ { original: original, text: text, candidates: [], ambiguities: [] } ]
      end)
    end

    private

    def request_plan(texts, membership, consultation)
      raise InvalidInput unless text_list?(texts)

      provider = adapter(membership, consultation: consultation)
      raise Unavailable unless provider

      check_input_length!(consultation ? texts + [ consultation.original.body ] : texts)
      result = call_adapter { provider.call(texts: texts.map(&:dup)) }
      return result if result.is_a?(SectionPlan)

      raise Error unless valid_proposals?(texts, result)

      result
    end

    def check_input_length!(texts)
      limit = Settings.max_input_characters
      raise Unavailable unless limit
      raise InputTooLong, limit if texts.sum(&:length) > limit
    end

    def authorize_send!(membership, consultation)
      production = Rails.env.production?
      reserve_attempt!(membership) if production

      # Recheck after the quota transaction has committed and released its locks.
      if consultation
        raise Unavailable unless consultation.current?
      elsif production
        ensure_active_membership!(membership)
      end
    rescue ActiveRecord::ActiveRecordError, PG::Error
      raise Unavailable, cause: nil
    end

    def reserve_attempt!(membership)
      ensure_active_membership!(membership)
      DailyQuota.reserve!(user_id: membership.user_id)
    end

    def ensure_active_membership!(membership)
      active = Membership.uncached do
        Membership.active.exists?(id: membership.id, team_id: membership.team_id, user_id: membership.user_id)
      end
      raise Unavailable unless active
    end

    def valid_proposals?(originals, proposals)
      return false unless text_list?(proposals) && proposals.length == originals.length

      originals.zip(proposals).all? { |original, proposal| Formatting.valid?(original, proposal) }
    end

    def call_adapter
      yield
    rescue ::Timeout::Error
      raise Timeout, cause: nil
    rescue IOError, SocketError, SystemCallError
      raise ConnectionFailed, cause: nil
    end

    def text_list?(list)
      list.is_a?(Array) && list.any? && list.all? { |text| text.is_a?(String) && text.present? }
    end
  end
end
