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
        text = parts.fetch(i).fetch(:text)
        next review_part(text, proposal) unless proposal in { headings: [ "omit" ] }

        raise Error unless proposal in { rewrite: "", candidates: [], ambiguities: [] }

        accepted << i unless PROTECTED.match?(text) || ParticipantSafety.explicit_action?(text)
        proposal.merge(headings: [])
      end
      [ checked, allowed_omissions(parts, accepted) ]
    end

    def self.allowed_omissions(parts, accepted)
      return [] if accepted.size == parts.size || parts.any? { |part| DecisionCondition.match?(part.fetch(:text)) }

      accepted
    end

    def self.review_part(text, proposal)
      return proposal unless proposal in { ambiguities: Array => flags, rewrite: String => draft }

      if ParticipantSafety.unclear_actor?(text) && !flags.include?("actor")
        proposal.merge(ambiguities: flags + [ "actor" ])
      elsif !draft.empty? && unsafe_rewrite?(text, draft)
        proposal.merge(rewrite: "")
      else
        proposal
      end
    end

    def self.unsafe_rewrite?(text, draft)
      DecisionCondition.match?(text) || DecisionCondition.match?(draft) ||
        ParticipantSafety.changed_actions?(text, draft)
    end
    private_class_method :allowed_omissions, :review_part, :unsafe_rewrite?
  end
end
