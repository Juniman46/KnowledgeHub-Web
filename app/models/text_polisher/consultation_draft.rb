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
    UNCERTAINTY = /[？?]|かも|と思|みたい|っぽ|らしい|たぶん|多分|おそらく|可能性|ような/
    TERM = /\p{Han}+|[\p{Katakana}ー]+|\p{Latin}+|\p{N}+|[ぁ-ん]+/
    NUMBER = /[+−-]?\p{N}+(?:[.,:]\p{N}+)*/
    FACT = Regexp.union(NUMBER, UNCERTAINTY)
    JOINERS = %w[の で に は と が から について].freeze
    private_constant :TITLE_LIMIT, :FORMAT, :UNCERTAINTY, :TERM, :NUMBER, :FACT, :JOINERS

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
      return false unless (title.scan(NUMBER) - source.scan(NUMBER)).empty?

      words = title.scan(TERM) - JOINERS
      words.any? && words.all? { |word| title_term?(source, word) }
    end

    def title_term?(source, word)
      return true if source.include?(word)
      return true if word == "異音" && source.match?(/(?:[ァ-ヺー]{2,}って|変な|おかしな|気になる)音/)

      # A particle may be joined to a kana word, as in 「でまた」.
      JOINERS.any? { |particle| word.start_with?(particle) && source.include?(word.delete_prefix(particle)) }
    end

    def faithful_body?(source, body)
      return false if body.blank? || body.length > (source.length * 2) + 20
      return false unless source.scan(FACT) == body.scan(FACT)

      original = source.delete("\r\n")
      edited = body.strip.delete("\n")
      !ParticipantSafety.changed_actions?(original, edited) && RewriteSafety.review(original, edited, []) == edited
    end
  end
end
