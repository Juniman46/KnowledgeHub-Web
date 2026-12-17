class TextPolisher
  # These checks catch common changes of meaning. The author still reviews the
  # draft. A suspect edit falls back to this part only, with no second request.
  class RewriteSafety
    IDENTIFIER = %r{[+\-−]?[a-zA-Z0-9０-９]+(?:[.:/_-][a-zA-Z0-9０-９]+)*(?:年|月|日|時|分|秒|回|台|個|枚|度|円|件|人|[%％])?}
    UNSAFE_FORMAT = /[\p{Cc}\p{Cf}■<>@]|未[、。]|。とは|仲間の返信|対応メモ|発言者/
    ACTIONS = /交換窓口|交換|修理|点検|依頼|連絡|確認|回答|返信|窓口|原因|要因|理由|抜|挿|差し|外し|入れ/
    INTERACTIONS = /報告|相談|通知|伝え|案内|提案|頼ま|され|してもら|変更|設定|渡|運|借|貸|届け/
    CONDITIONS = /同じ|新品|新し[いか]|別の|例外|以外|ただし|場合|なら/
    TIME = /前回|以前|当時|昨年|去年|過去|明日|次回|後で|来週|これから|今日|本日|当日|昨日|今回|今朝|午前|午後|前|後/
    # Compare events in order so a negation cannot migrate to a different action.
    MARKERS = {
      negative: /未|ない|なかった|ません(?!か)|なくて|ず|ぬ|なし|無し|んかった|てへん|動かん/,
      limited: /だけ|のみ|限り|限定/,
      requested: /頼ん|頼み/,
      waiting: /待[ちっつた]|保留/,
      planned: /予定|つもり|検討中|したい/,
      suggestion: /どう(?:でしょう|ですか|か)|ませんか|ください|ましょう|お勧め|おすすめ|方がいい|ほうがいい/,
      completed: /完了|済|解決|復旧|成功|直った|直りました|治った|治りました/,
      discovered: /(?:分|わ)か(?:った|りました)|判明/
    }.freeze
    EVENTS = Regexp.union(IDENTIFIER, ACTIONS, INTERACTIONS, CONDITIONS, TIME, *MARKERS.values)
    private_constant :IDENTIFIER, :UNSAFE_FORMAT, :ACTIONS, :INTERACTIONS, :CONDITIONS, :TIME, :MARKERS, :EVENTS

    def self.review(original, draft, labels)
      return original if UNSAFE_FORMAT.match?(draft) || draft.length > (original.length * 2) + 20
      return original unless HeadingSafety.filter(draft, labels) == labels
      return original unless events(original) == events(draft, source: original) && related?(original, draft)

      draft.strip
    end

    # Interleave roles with actions. "ミナが業者が交換したと報告" and
    # "ミナが交換し、業者が報告" have identical names and verbs in isolation.
    def self.events(text, source: nil)
      events = ParticipantSafety.bindings(text, source: source)
      text.scan(EVENTS) do |token|
        marker = MARKERS.find { |_, pattern| pattern.match?(token) }&.first || token
        events << [ Regexp.last_match.begin(0), marker ]
      end
      events.sort_by(&:first).map(&:last)
    end

    def self.related?(original, draft)
      # Avoid introducing names, equipment or actions from another speaker.
      terms = draft.scan(/\p{Han}{2,}|[\p{Katakana}ー]+|\p{Han}(?=[がは])/)
      return false unless terms.all? { |term| original.include?(term) || term == "行動" }

      words = original.scan(/\p{Han}|[\p{Katakana}ー]+/).uniq
      return Formatting.valid?(original, draft) if words.empty?

      shared = words & draft.scan(/\p{Han}|[\p{Katakana}ー]+/)
      shared.length * 2 >= words.length
    end
    private_class_method :events, :related?
  end
end
