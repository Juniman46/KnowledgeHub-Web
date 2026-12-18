class TextPolisher
  class SectionPlan
    AMBIGUITIES = %w[actor object battery].freeze
    MAX_CANDIDATES = 3
    MAX_CANDIDATE_LENGTH = 20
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

    def initialize(items, summary: false)
      @summary = summary
      @items = items
    end

    def render(texts)
      checked_sources(texts).map do |entries|
        entries.all? { |entry| entry.headings.empty? } ? entries.map(&:text).join : render_headings(entries)
      end
    end

    def review(texts)
      checked_sources(texts).map { |entries| entries.map(&:review) }
    end

    private

    def checked_sources(texts)
      raise Error unless @items.is_a?(Array) && @items.length == texts.length

      self.class.sources(texts).zip(@items, texts).map do |source, item, original|
        classifications = validate_source(item, source)
        build_parts(source.fetch(:parts), classifications, original)
      end
    end

    def build_parts(parts, proposals, original)
      proposals, omissions = SummaryParts.prepare(parts, proposals) if @summary
      parts.zip(proposals).map.with_index do |(part, proposed), index|
        entry = Part.new(part, proposed, original)
        entry.omit! if omissions&.include?(index)
        entry
      end
    end

    def validate_source(item, source)
      raise Error unless item in { source_index: Integer => index, parts: Array => classifications, **nil }
      raise Error unless index == source.fetch(:source_index) && classifications.length == source.fetch(:parts).length

      classifications
    end

    def render_headings(entries)
      entries.chunk(&:headings).map do |headings, group|
        heading = headings.empty? ? UNCLASSIFIED_HEADING : "■ #{LABELS.values_at(*headings).join('・')}"
        "#{heading}\n#{group.map(&:text).join}"
      end.join("\n\n")
    end

    class Part
      attr_reader :text, :headings

      def initialize(part, proposed, source)
        validate!(part.fetch(:part_index), proposed)
        @original = part.fetch(:text)
        @ambiguities = proposed.fetch(:ambiguities)
        @candidates = source_candidates(source, proposed.fetch(:candidates))
        @headings = checked_headings(proposed.fetch(:headings))
        @text = checked_text(proposed.fetch(:rewrite))
      end

      def omit!
        @omitted = true
      end

      def review
        if @omitted
          return { omitted: true, text: "", original: @original, ambiguities: [], candidates: [], headings: [] }
        end

        { text: text, original: @original, ambiguities: @ambiguities, candidates: @candidates, headings: headings }
      end

      private

      def validate!(index, proposed)
        unless proposed in { part_index: Integer => actual, headings: Array => labels, rewrite: String,
                             ambiguities: Array => flags, candidates: Array => options, **nil }
          raise Error
        end
        raise Error unless actual == index
        raise Error unless labels == (labels & LABELS.keys) && flags == (flags & AMBIGUITIES)

        validate_options!(options)
      end

      def validate_options!(options)
        raise Error unless options.length <= MAX_CANDIDATES && options == options.uniq
        raise Error unless options.all? { |option| option.is_a?(String) && option.length <= MAX_CANDIDATE_LENGTH }
      end

      def source_candidates(source, options)
        return [] unless @ambiguities.include?("object")

        options.select { |option| option.match?(/\A[\p{L}\p{N}・-]+\z/) && source.include?(option) }
      end

      def checked_headings(labels)
        return [] if GROUPED_TEXT.match?(@original)

        HeadingSafety.filter(@original, LABELS.keys & labels)
      end

      def checked_text(draft)
        return @original if @ambiguities.any? || headings.empty? || draft.blank? || GROUPED_TEXT.match?(draft)

        RewriteSafety.review(@original, draft, headings)
      end
    end
    private_constant :Part
  end
end
