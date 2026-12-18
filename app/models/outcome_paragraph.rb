class OutcomeParagraph
  HEADINGS = %w[【結果】 【現状】 【補足】].freeze
  FIRST_PERSON = /(?:私|わたし|僕|ぼく|俺)(?=が|は|の|に|を|から)/
  SUGGESTION = /(?:てはどう(?:でしょうか?|ですか)|たらどうでしょうか?|ください|してみませんか)[。！？?!]?\z/
  private_constant :FIRST_PERSON, :SUGGESTION

  def self.compose(pairs, lead: nil, result: false)
    return current_status(pairs) unless lead

    conditions, notes = sections(pairs)
    heading = result ? "【結果】" : "【現状】"
    main = [ "#{heading}\n#{lead_sentence(*lead)}", *paragraphs(conditions) ].join("\n\n")
    notes.empty? ? main : "#{main}\n\n【補足】\n#{paragraphs(notes).join("\n\n")}"
  end

  def self.supplement_attributions(pairs)
    sections(pairs).last.map { |text, names, kind| [ signed(text, names, kind), names ] }
  end

  def self.sections(pairs)
    passages(pairs).partition { |text, _names, _kind| TextPolisher::DecisionCondition.match?(text) }
  end

  def self.current_status(pairs)
    lines = paragraphs(passages(pairs))
    lines.empty? ? "" : "【現状】\n#{lines.join("\n\n")}"
  end

  def self.lead_sentence(text, speaker, kind)
    name = honorific(speaker)
    return third_person(inline(text), name) if inline(text).match?(/\A#{FIRST_PERSON}/)

    source = kind == "progress" ? "対応メモ" : "記録"
    "#{name}の#{source}によると、#{third_person(inline(text), name)}"
  end

  def self.passages(pairs)
    authors_by_text(pairs).chunk { |(_text, kind), speakers| [ kind, speakers.to_a ] }.map do |(kind, names), entries|
      text = join_passages(entries.map { |(body, _kind), _speakers| body })
      [ text, names, kind ]
    end
  end

  def self.paragraphs(passages)
    passages.map { |passage| signed(*passage) }
  end

  def self.signed(text, names, kind)
    speakers = names.map { |name| honorific(name) }.join("・")
    return attributed(text, speakers) unless kind == "progress"

    "#{speakers}の以前の対応メモによると、#{third_person(text, speakers)}"
  end

  def self.attributed(text, names)
    if SUGGESTION.match?(text) && !text.match?(/[「」]|[。！？]./)
      "#{names}から「#{text}」との提案がありました。"
    elsif text.match?(/\A#{FIRST_PERSON}/)
      third_person(text, names)
    else
      "#{names}によると、#{third_person(text, names)}"
    end
  end

  def self.third_person(text, name)
    # A first-person pronoun in a quote can refer to someone else.
    TextPolisher::SectionPlan.sources([ text ]).first.fetch(:parts).map do |part|
      part.fetch(:text).sub(/\A(\p{Space}*)#{FIRST_PERSON}/) { "#{Regexp.last_match(1)}#{name}" }
    end.join
  end

  def self.honorific(speaker)
    name = inline(speaker)
    name.end_with?("さん") ? name : "#{name}さん"
  end

  def self.authors_by_text(pairs)
    authors = Hash.new { |hash, text| hash[text] = Set.new }
    pairs.each do |text, speaker, kind|
      passage = inline(text)
      authors[[ passage, kind ]] << inline(speaker) unless passage.empty?
    end
    authors
  end

  def self.join_passages(entries)
    entries.reduce do |body, text|
      body.end_with?("。", "？", "！", "?", "!", "、") ? "#{body}#{text}" : "#{body} #{text}"
    end
  end

  def self.inline(value)
    value.to_s.gsub(/\R+/, " ").gsub(/\A[[:space:]\uFEFF]+|[[:space:]\uFEFF]+\z/, "")
  end
  private_class_method :sections, :current_status, :lead_sentence, :passages, :paragraphs, :signed, :attributed,
                       :third_person, :honorific, :authors_by_text, :join_passages, :inline
end
