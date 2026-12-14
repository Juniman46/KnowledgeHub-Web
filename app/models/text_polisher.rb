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

  class << self
    def external_sending_enabled?
      Rails.env.development? && ENV["TEXT_POLISHER_OPENAI_ENABLED"] == "1"
    end

    def adapter
      return unless external_sending_enabled?

      api_key = ENV["OPENAI_API_KEY"].to_s.strip
      return unless api_key.match?(/\A[!-~]+\z/)

      OpenAiResponses.new(api_key: api_key)
    end

    def generate(texts:)
      raise InvalidInput unless text_list?(texts)

      provider = adapter
      raise Unavailable unless provider

      result = call_adapter(provider, texts.map(&:dup))
      return result.render(texts) if result.is_a?(SectionPlan)

      raise Error unless valid_proposals?(texts, result)

      result
    end

    private

    def valid_proposals?(originals, proposals)
      return false unless text_list?(proposals) && proposals.length == originals.length

      originals.zip(proposals).all? { |original, proposal| Formatting.valid?(original, proposal) }
    end

    def call_adapter(provider, texts)
      provider.call(texts: texts)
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
