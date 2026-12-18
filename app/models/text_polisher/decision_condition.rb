class TextPolisher
  # Explicit constraints should survive even an incorrect omission or rewrite.
  # Keep the speaker's whole passage: an exception may refer to a previous sentence.
  module DecisionCondition
    CONDITION = /(?:
      ただし|但し|例外|条件|場合|とき|の際|際[はにも、]|時[はも、]|(?<!\p{N})時に|
      なら|なくては|でないと|れば|もし[、も]|通常は|原則|雨天|荒天|雨の日|濡れ|
      たら(?!、?(?:共有|報告)してください|[^。！？]*[分わ]か(?:った|りました)(?:[。！？]|\z))|
      (?:平日|週末|土日祝?|休日|祝日|[月火水木金土日]曜日)(?:は|に|の|だけ|、)
    )/x
    RESTRICTION = /(?:
      のみ|限[るりらっ]|限定|専用|以外|除[くきい]|対象外|しか(?:使|利用|でき|な)|
      まで|以内|以上|以下|未満|超え|禁止|厳禁|不可|必須|要承認|要許可|必ず|必要|
      できません|使えません|ないで|ないこと|いけません|ない(?:[。、！]|\z)|ず[、。]|を避け|
      停止|中止|休止|再発|見合わせ|控え|承認後|許可後|許可制|要予約|要確認|お断り|危険|注意
    )/x
    # A reported shift in start time alone is context. Keep restrictions
    # such as "予約者だけ入室可に変更されていました" in the result.
    ONLY = /だけ(?!\p{N}{1,2}時から\p{N}{1,2}時に変更(?:され|し)てい(?:た|ました)(?:[。！？]|\z))/
    private_constant :CONDITION, :RESTRICTION, :ONLY

    def self.match?(text)
      CONDITION.match?(text) || RESTRICTION.match?(text) || ONLY.match?(text)
    end
  end
end
