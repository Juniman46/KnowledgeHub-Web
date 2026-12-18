class TextPolisher
  class OutcomeStatus
    PENDING = /待ち|待って|予定|手配中|対応中|作業中|確認中|調査中|依頼中|未(?:確認|対応|完了|実施|交換|解決)|まだ|つもり/
    HISTORICAL = /前回|以前|当時|昔|過去|先日|昨日|先週|昨年|去年/
    FINISHED = /(?:
      (?:復旧|解決|完了|回復|改善|成功|失敗|判明|再開|終了|確保|交換|修理|返却|変更|動作|起動)(?:した|しました|済み(?:です)?)|
      (?:そろい|揃い|動き|直り|治り|戻り|分かり|わかり|でき|使えるようになり|を合わせ)ました|
      そろった|揃った|動いた|直った|戻った|分かった|わかった|できた|使えるようになった|を合わせた|
      (?:復旧|改善|解決|起動|動作)し(?:なかった|ませんでした)|動(?:かなかった|きませんでした)
    )[。！!]*\z/x
    private_constant :PENDING, :HISTORICAL, :FINISHED

    def self.confirmed?(parts)
      last = parts.reverse.find { |part| !part[:omitted] }
      return false unless last && factual?(Array(last[:headings]))

      text = last.fetch(:original).strip
      !text.match?(HISTORICAL) && !text.match?(PENDING) && text.match?(FINISHED)
    end

    def self.factual?(labels)
      !labels.include?("advice") && labels.intersect?(%w[tried found status])
    end
    private_class_method :factual?
  end
end
