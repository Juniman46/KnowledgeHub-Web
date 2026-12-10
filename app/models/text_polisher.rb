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
    # No external adapter is installed until a provider and budget are chosen.
    attr_reader :adapter

    def generate(texts:)
      raise InvalidInput unless text_list?(texts)
      raise Unavailable unless adapter

      result = call_adapter(texts.map(&:dup))
      raise Error unless text_list?(result) && result.length == texts.length

      result
    end

    private

    def call_adapter(texts)
      adapter.call(texts: texts)
    rescue ::Timeout::Error
      raise Timeout
    rescue IOError, SocketError, SystemCallError
      raise ConnectionFailed
    end

    def text_list?(list)
      list.is_a?(Array) && list.any? && list.all? { |text| text.is_a?(String) && text.present? }
    end
  end
end
