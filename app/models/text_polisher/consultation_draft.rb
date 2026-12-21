class TextPolisher
  # Only the author's new text may leave the team. No search hits, account
  # details, attachments, citations or existing title are part of the input.
  class ConsultationDraft
    TITLE_LIMIT = 18
    FORMAT = {
      type: "json_schema", name: "consultation_draft", strict: true,
      schema: {
        type: "object", additionalProperties: false, required: %w[title body],
        properties: { title: { type: "string", maxLength: TITLE_LIMIT }, body: { type: "string" } }
      }
    }.freeze
    QUALIFIER = /
      [？?]|(?:ですか|ますか|でしたか|ましたか|でしょうか|っけ)(?=[。\s]|\z)|
      はず|筈|かも|と思|みたい|っぽ|らしい|たぶん|多分|おそらく|恐らく|可能性|ような|
      推測|推定|未確認|不明|うろ覚え|かどうか|と記憶|気が[すし]|と聞|とのこと|(?<=[ただ])そう
    /x
    CLAIM = /した|された|です|済|完了|判明|確定|故障|破損|原因|交換後|修理後/
    TITLE_CAVEAT = Regexp.union(QUALIFIER, /ない|ません|なかった|未|予定|つもり|したい/)
    TERM = /\p{Han}+|[\p{Katakana}ー]+|\p{Latin}+|\p{N}+|[ぁ-ん]+/
    NUMBER = /[+−-]?\p{N}+(?:[.,:]\p{N}+)*/
    # Keep qualifiers in context. Counting them alone would let a draft move
    # "はず" from an uncertain repair to a different, observed symptom.
    FACT = Regexp.union(NUMBER, QUALIFIER)
    QUALIFIED_FACT = Regexp.union(FACT, /\p{Han}{2,}|[\p{Katakana}ー]+/)
    JOINERS = %w[の で に は と が から について].freeze
    private_constant :TITLE_LIMIT, :FORMAT, :QUALIFIER, :CLAIM, :TITLE_CAVEAT,
                     :TERM, :NUMBER, :FACT, :QUALIFIED_FACT, :JOINERS

    def initialize(membership)
      @membership = membership
    end

    # TextPolisher rechecks this after the committed daily quota reservation.
    def current?
      return false unless @membership&.persisted? && !@membership.left_at?

      Membership.uncached do
        Membership.active.joins(:team).merge(Team.normal).exists?(
          id: @membership.id, user_id: @membership.user_id, team_id: @membership.team_id
        )
      end
    end

    def payload(body)
      instructions = PolishingPrompt.draft
      raise Unavailable unless instructions

      { instructions: instructions, input: JSON.generate(body: body), text: { format: FORMAT } }
    end

    def proposal(source, output)
      raise Error unless output in { title: String => title, body: String => body, **nil }
      raise Error unless grounded_title?(source, title) && faithful_body?(source, body)

      { title: title.strip, body: body.strip }
    end

    private

    def grounded_title?(source, title)
      return false if title.blank? || title.length > TITLE_LIMIT || title.match?(/[\p{Cc}\p{Cf}<>@]/)
      return false unless supported_claim?(source, title)

      words = title.scan(TERM) - JOINERS
      words.any? && words.all? { |word| title_term?(source, word) }
    end

    # A neutral topic can use words from several sentences. A claim must be
    # supported by one sentence without omitting a hedge or question.
    def supported_claim?(source, title)
      return false unless (title.scan(NUMBER) - source.scan(NUMBER)).empty?
      return true unless CLAIM.match?(title)

      source.split(/(?<=[。！？!?])/).any? do |sentence|
        sentence.include?(title) && sentence.scan(TITLE_CAVEAT) == title.scan(TITLE_CAVEAT)
      end
    end

    def title_term?(source, word)
      return true if source.include?(word)
      return true if word == "異音" && source.match?(/(?:[ァ-ヺー]{2,}って|変な|おかしな|気になる)音/)

      # A particle may be joined to a kana word, as in 「でまた」.
      JOINERS.any? { |particle| word.start_with?(particle) && source.include?(word.delete_prefix(particle)) }
    end

    def faithful_body?(source, body)
      return false if body.blank? || body.length > (source.length * 2) + 20

      pattern = QUALIFIER.match?(source) ? QUALIFIED_FACT : FACT
      return false unless source.scan(pattern) == body.scan(pattern)

      original = source.delete("\r\n")
      edited = body.strip.delete("\n")
      !ParticipantSafety.changed_actions?(original, edited) && RewriteSafety.review(original, edited, []) == edited
    end
  end
end
