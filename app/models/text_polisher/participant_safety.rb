class TextPolisher
  # Protect explicit subjects, destinations and objects, including repeated
  # names. Vocabulary alone misses "受付が講師に" → "講師が受付に".
  class ParticipantSafety
    WORD = /[\p{Han}\p{Katakana}ー\p{Latin}\p{N}]/
    NOUN = /(?<!#{WORD})#{WORD}+(?:さん|たち|くん|さま)?|[ぁ-ん]{1,8}(?:さん|くん|さま)|わたし|ぼく|あなた|だれ/
    BINDING = /(#{NOUN})\p{Space}*(が|は|を|に|へ|から)/
    ROLES = { "は" => "が", "へ" => "に" }.freeze
    private_constant :WORD, :NOUN, :BINDING, :ROLES

    def self.bindings(text, source: nil)
      explicit = source&.scan(BINDING)&.to_set(&:first)
      bindings = []
      text.scan(BINDING) do |term, particle|
        match = Regexp.last_match
        next if source && !explicit.include?(term) && omitted_particle?(source, match)

        # Distinguish e.g. 受付の時計 and 講師の時計 even when 時計 is repeated.
        qualifier = match.pre_match[/(#{NOUN})\p{Space}*の\p{Space}*\z/, 1]
        bindings << [ match.begin(2), [ qualifier, term, ROLES.fetch(particle, particle) ] ]
      end
      bindings
    end

    # "音出なかった" → "音は出ませんでした" is safe. Do not change "受付で"
    # into "受付は", or infer a new actor with が from an unrelated mention.
    def self.omitted_particle?(source, match)
      term, particle = match.captures
      return false unless %w[は を].include?(particle)

      following = match.post_match[WORD]
      return false unless following

      source.match?(/#{Regexp.escape(term)}(?!\p{Space}*(?:[でにへがはのを]|から))[、,\p{Space}ぁ-ん]*#{following}/)
    end
    private_class_method :omitted_particle?
  end
end
