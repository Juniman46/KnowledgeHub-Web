class TextPolisher
  class HeadingSafety
    ADVICE = /(?:
      て(?:みて)?はどう(?:でしょうか?|ですか|か)|たらどう(?:でしょうか?|ですか|か)|
      しませんか|ください|をお勧めします|をおすすめします|
      (?:すると|した(?:ほう|方)が)(?:よい|良い|いい)(?:です)?|するよう教えてもら(?:った|いました)
    )\z/x
    QUESTION_OR_HYPOTHESIS = /
      [？?]|(?:でしょうか|ですか|ましたか|したか)\z|
      \A(?:もし|仮に|例えば|たとえば|予定では|想定では)|場合(?:は|に|の)|としたら|かどうか|
      (?:したら|した後|できた後).*(?:します|行います|つもりです|予定です)\z
    /x
    UNCERTAIN_OR_REPORTED = /
      っぽ(?:い|く|かった)|かもしれ|かも(?:です)?\z|と思(?:う|いま(?:す|した)|った|って|われ)|
      可能性|おそらく|恐らく|たぶん|多分|はず(?:です)?\z|(?:た|だ)(?:そう|らしい)(?:です|でした)?\z|
      とのこと|と聞(?:い|き)|と言(?:われ|っていた)
    /x
    UNPERFORMED = /(?:
      未(?:実施|交換|修理|対応|点検|確認)(?:です|でした)?|
      (?<!改善|完了|復旧|動作|回復|成功|解決|変化|起動)(?:して|行って)(?:い?ません(?:でした)?|い?ない|い?なかった)|
      (?:実施|着手|交換|修理|点検|操作|作業)しませんでした
    )(?=\z|が|けど|けれど)/x
    PENDING_ACTION = /(?:
      したがって(?:います|いる)|したい(?:です)?|する(?:予定|つもり)(?:です)?|
      (?:明日|後で|これから|次回).*(?:します|行います|やります)
    )\z/x
    SEPARATE_ACTION = /(?:
      (?:しました|(?<![まで])した)(?:が(?!っ)|けど|けれど|[、,])|
      して[、,\p{Space}]*(?=まだ|その後|[\p{Han}\p{Katakana}])
    )/x
    WAITING = /(?:
      (?:回答|返答|返信|返事)(?:を?待(?:ち(?:です)?|っています|っている)|[はが](?:まだ)?(?:来て|届いて)いません)|
      まだ(?:回答|返答|返信|返事)がありません
    )\z/x
    DISCOVERY = /(?:が|は)(?:分か(?:った|りました)|わか(?:った|りました)|判明(?:した|しました)|確認でき(?:た|ました))/
    DISCOVERY_END = /#{DISCOVERY}\z/
    UNVERIFIED_CAUSE = /(?:原因|要因|理由)(?:が|は).+にあります\z/
    PAST_ONLY = /\A(?:(?:前回|以前|当時|昔|昨年|去年)(?:は|も|[,、\p{Space}]|同じ)|過去(?:は|に))/
    PRESENT = /(?:今(?:は|も)|現在|今回(?:は|も)|現時点|本日(?:は|も)|今日(?:は|も))/
    FACT_END = /(?:ました|した|済み(?:です)?)\z/
    ADVICE_CUE = /(?:提案|助言|勧め|してはどう|したらどう|したほうが|した方が|するよう)/
    private_constant :ADVICE, :QUESTION_OR_HYPOTHESIS, :UNCERTAIN_OR_REPORTED, :UNPERFORMED, :PENDING_ACTION,
                     :SEPARATE_ACTION, :WAITING, :DISCOVERY, :DISCOVERY_END, :UNVERIFIED_CAUSE, :PAST_ONLY,
                     :PRESENT, :FACT_END, :ADVICE_CUE

    def self.filter(text, headings)
      sentence = text.strip
      statement = sentence.sub(/[。！？!?]+\z/, "")
      return [] if UNCERTAIN_OR_REPORTED.match?(statement)

      if ADVICE.match?(statement)
        return headings & [ "advice" ] unless SEPARATE_ACTION.match?(statement) || DISCOVERY.match?(statement)
      elsif QUESTION_OR_HYPOTHESIS.match?(sentence) || QUESTION_OR_HYPOTHESIS.match?(statement)
        return []
      end

      headings - blocked_headings(statement)
    end

    def self.blocked_headings(statement)
      rejected = []
      rejected << "tried" if standalone_unperformed?(statement)
      rejected << "found" if UNVERIFIED_CAUSE.match?(statement) || waiting_without_result?(statement)
      rejected << "advice" if FACT_END.match?(statement) && !ADVICE_CUE.match?(statement)
      rejected.concat(temporal_mismatches(statement))
    end

    def self.standalone_unperformed?(statement)
      (UNPERFORMED.match?(statement) || PENDING_ACTION.match?(statement)) && !SEPARATE_ACTION.match?(statement)
    end

    def self.waiting_without_result?(statement)
      WAITING.match?(statement) && !DISCOVERY.match?(statement)
    end

    def self.temporal_mismatches(statement)
      return [] if PRESENT.match?(statement)
      return %w[tried status] if PAST_ONLY.match?(statement)

      DISCOVERY_END.match?(statement) ? [ "status" ] : []
    end
    private_class_method :blocked_headings, :standalone_unperformed?, :waiting_without_result?, :temporal_mismatches
  end
end
