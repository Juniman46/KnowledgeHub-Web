class TextPolisher
  class SectionPlan
    LABELS = {
      "tried" => "試したこと",
      "found" => "分かったこと",
      "status" => "現在の状況",
      "advice" => "提案・助言"
    }.freeze
    UNCLASSIFIED_HEADING = "■ 原文（分類なし）".freeze
    QUOTE_PAIRS = { "「" => "」", "『" => "』", "“" => "”", '"' => '"' }.freeze
    QUOTE_MARKS = /[「」『』“”"]/
    BRACKETS = /[（）()【】［］\[\]]/
    GROUPED_TEXT = Regexp.union(QUOTE_MARKS, BRACKETS)
    SENTENCE_BOUNDARY = /(?<=[。！？])(?=\p{Space}*[^。！？\p{Space}])/
    private_constant :QUOTE_PAIRS, :QUOTE_MARKS, :BRACKETS, :GROUPED_TEXT, :SENTENCE_BOUNDARY

    def self.sources(texts)
      texts.map.with_index do |text, source_index|
        parts = sentences(text).map.with_index { |part, part_index| { part_index: part_index, text: part } }
        { source_index: source_index, parts: parts }
      end
    end

    def self.sentences(text)
      return [ text ] if BRACKETS.match?(text)
      return text.split(SENTENCE_BOUNDARY) unless QUOTE_MARKS.match?(text)
      return [ text ] unless balanced_quotes?(text)

      split_quoted_sentences(text)
    end

    def self.balanced_quotes?(text)
      # Escapes and multiple straight-quote pairs can make nesting ambiguous.
      return false if text.include?('\\"') || text.count('"') > 2

      text.scan(QUOTE_MARKS).each_slice(2).all? do |opening, closing|
        closing && QUOTE_PAIRS[opening] == closing
      end
    end

    def self.split_quoted_sentences(text)
      inside_quote = false
      text.split(SENTENCE_BOUNDARY).each_with_object([]) do |fragment, parts|
        if inside_quote
          parts.last << fragment
        else
          parts << fragment
        end
        inside_quote = !inside_quote if fragment.scan(QUOTE_MARKS).length.odd?
      end
    end
    private_class_method :sentences, :balanced_quotes?, :split_quoted_sentences

    def initialize(items)
      @items = items
    end

    def render(texts)
      raise Error unless @items.is_a?(Array) && @items.length == texts.length

      self.class.sources(texts).zip(@items).map { |source, item| render_source(source, item) }
    end

    private

    def render_source(source, item)
      parts = source.fetch(:parts)
      classifications = validate_source(item, source.fetch(:source_index), parts.length)
      entries = parts.zip(classifications).map { |part, classification| render_part(part, classification) }
      return entries.map(&:first).join if entries.none? { |_, headings| headings.any? }

      render_headings(entries)
    end

    def validate_source(item, source_index, part_count)
      raise Error unless item in { source_index: Integer => index, parts: Array => classifications, **nil }
      raise Error unless index == source_index && classifications.length == part_count

      classifications
    end

    def validate_part(part, classification)
      unless classification in { part_index: Integer => index, headings: Array => headings,
                                 rewrite: String => draft, **nil }
        raise Error
      end
      raise Error unless index == part.fetch(:part_index) && headings.uniq == headings
      raise Error unless headings.all? { |heading| LABELS.key?(heading) }

      [ LABELS.keys & headings, draft ]
    end

    def render_part(part, classification)
      headings, draft = validate_part(part, classification)
      original = part.fetch(:text)
      labels = GROUPED_TEXT.match?(original) ? [] : HeadingSafety.filter(original, headings)
      return [ original, labels ] if labels.empty? || draft.blank? || GROUPED_TEXT.match?(draft)

      [ RewriteSafety.review(original, draft, labels), labels ]
    end

    def render_headings(entries)
      entries.chunk(&:last).map do |headings, group|
        heading = headings.empty? ? UNCLASSIFIED_HEADING : "■ #{LABELS.values_at(*headings).join('・')}"
        "#{heading}\n#{group.map(&:first).join}"
      end.join("\n\n")
    end
  end
end
