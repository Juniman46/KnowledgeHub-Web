class TextPolisher
  class Formatting
    CONNECTIVE = /(?:[しせっ]て|んで|してから|ので|けれども?|(?:ました|ません|でした)が)\z/
    CLAUSE_START = /\A[\p{Han}\p{Katakana}]\z/
    SENTENCE_END = %w[。 ！ ？].freeze
    private_constant :CONNECTIVE, :CLAUSE_START, :SENTENCE_END

    def self.valid?(original, proposal)
      return false unless original.valid_encoding? && proposal.valid_encoding?

      source = original.chars
      edited = proposal.chars
      position = consume_source(source, edited)
      return false unless position

      suffix = edited.drop(position)
      suffix.empty? || (suffix == [ "。" ] && /\A[\p{L}\p{N}\p{M}]\z/.match?(source.last))
    end

    def self.consume_source(source, edited)
      position = 0
      source.each_with_index do |character, index|
        position += 1 if character != edited[position] && insertion_allowed?(edited[position], source, index)
        return nil unless character == edited[position]

        position += 1
      end
      position
    end

    def self.insertion_allowed?(character, source, index)
      return false if index.zero?

      case character
      when "、"
        CLAUSE_START.match?(source[index]) && connective_before?(source, index)
      when "\n"
        SENTENCE_END.include?(source[index - 1]) && /\A[\p{L}\p{N}]\z/.match?(source[index])
      end
    end

    # Infer clause boundaries only from a short list of connective suffixes.
    def self.connective_before?(source, position)
      start = [ position - 4, 0 ].max
      CONNECTIVE.match?(source[start...position].join)
    end
    private_class_method :consume_source, :insertion_allowed?, :connective_before?
  end
end
