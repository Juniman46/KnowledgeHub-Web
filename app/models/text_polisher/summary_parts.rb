class TextPolisher
  # Never drop a selected source entirely. A missing index or a rewrite
  # paired with "omit" is invalid even if we would have kept the original.
  class SummaryParts
    PROTECTED = /(?:
      [\p{N}年月日時分秒]|だけ|のみ|限り|以外|場合|なら|ただし|必要|違|変更|交換|依頼|確認|未|待|否|不|ない|ません|ず|
      不可|故障|中止|危険|禁止|注意|予定|報告|訂正|実施|完了|点検|修理|設定|伝え|頼|連絡|相談|渡|運[びぶん]|借|貸|
      担当|業者|受付|講師|スタッフ|先生|さん[がはに]|私[がは]|した|しました|でき|可能|動[くいか]|止ま|使[えうっ]|違う
    )/x
    private_constant :PROTECTED

    def self.prepare(parts, proposals)
      accepted = []
      checked = proposals.map.with_index do |proposal, i|
        next proposal unless proposal.is_a?(Hash) && proposal[:headings] == [ "omit" ]

        raise Error unless proposal in { rewrite: "", candidates: [], ambiguities: [] }

        accepted << i unless PROTECTED.match?(parts.fetch(i).fetch(:text))
        proposal.merge(headings: [])
      end
      accepted.clear if accepted.size == parts.size
      [ checked, accepted ]
    end
  end
end
