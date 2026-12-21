# Rank only published consultation text. No draft text, search terms or embeddings leave the process.
class ConsultationMatch
  STATUSES = %w[open completed].freeze

  def self.find(team:, title:, body:)
    query = Terms.new([ title, body ].join("\n"))
    return [] if query.empty?

    records = team.records.where(origin: "consultation", status: STATUSES)
    new(query).rank(records.preload(original_entry: :latest_version, replies: :latest_version,
                                    outcome_entry: :latest_version))
  end

  def self.summary(record, question:)
    new(Terms.new(question)).summary(record)
  end

  def initialize(query)
    @query = query
  end

  # Keep one winner per status across *all* batches, even for old resolutions.
  def rank(records)
    winners = {}
    records.find_each(batch_size: 100) do |record|
      score = @query.score(terms_for(record))
      next unless score.positive?

      candidate = [ score, record.updated_at, record.id, record ]
      winners[record.status] = [ winners[record.status], candidate ].compact.max
    end
    winners.values.sort.reverse.map(&:last)
  end

  def summary(record)
    return { symptom: nil, result: nil, reference: nil } unless record.consultation? && STATUSES.include?(record.status)

    { symptom: excerpt(text(record.original_entry)), result: excerpt(outcome(record)),
      reference: relevant_reply(record) }
  end

  private

  def terms_for(record)
    source = [ record.title, text(record.original_entry) ]
    discussion = [ outcome(record), *record.replies.map { |reply| text(reply) } ]
    Terms.new(source.join("\n"), discussion.join("\n"))
  end

  def text(entry)
    entry&.displayed_version&.body
  end

  def outcome(record)
    text(record.outcome_entry) if record.completed?
  end

  def excerpt(body)
    body.to_s.strip.presence&.truncate(120, omission: "…")
  end

  def relevant_reply(record)
    replies = record.replies.filter_map do |reply|
      body = text(reply)
      relevance = @query.overlap(Terms.new(body))
      [ relevance, reply, body ] if relevance.positive?
    end
    _, reply, body = replies.max_by(&:first)
    "#{reply.author_name}：#{excerpt(body)}" if reply
  end

  # Use distinct terms so repeating the same symptom never inflates its score.
  class Terms
    NOISE = /異音|変な音|音[がは]?(?:鳴|出|する|し[たてま])|カタン|かたん|カタカタ|ガタガタ|ギシギシ|ぎしぎし|きしみ|軋み/
    GENERIC = %w[相談 確認 連絡 注意 必要 予定 場合 方法 質問 今日 昨日 明日 今回 前回 対応 客様 スタッフ レッスン].freeze
    APPARATUS = %w[リフォーマー スプリング キャリッジ].freeze

    attr_reader :numbers, :words, :all_words

    def initialize(subject, discussion = "")
      subject = normalize(subject)
      discussion = normalize(discussion)
      @numbers = equipment_numbers(subject).presence || equipment_numbers(discussion)
      @words = tokenize(subject)
      @all_words = words | tokenize(discussion)
    end

    def empty?
      words.empty?
    end

    def score(candidate)
      return 0 if conflicting_number?(candidate)

      shared = words & candidate.all_words
      return 0 unless supported?(candidate, shared)

      # Prioritize the machine number, then terms in the consultation itself over those in the discussion.
      bonus = numbers.intersect?(candidate.numbers) ? 12 : 0
      bonus + (2 * overlap(candidate)) + shared.size
    end

    def overlap(candidate)
      (words & candidate.words).size
    end

    private

    def equipment_numbers(text)
      text.scan(/\d+(?=\s*(?:番(?!号)|号機))/).uniq
    end

    def conflicting_number?(candidate)
      numbers.any? && candidate.numbers.any? && !numbers.intersect?(candidate.numbers)
    end

    def supported?(candidate, shared)
      return false if shared.empty?
      return false if words.include?("異音") && !shared.include?("異音")
      return true if shared.size > 1 || numbers.intersect?(candidate.numbers) || words == shared

      distinctive?(candidate, shared.first)
    end

    def distinctive?(candidate, word)
      return words.intersect?(APPARATUS) && candidate.all_words.intersect?(APPARATUS) if word == "異音"

      word.size >= 3 && !APPARATUS.include?(word)
    end

    def normalize(text)
      text.to_s.unicode_normalize(:nfkc).downcase.gsub(NOISE, " 異音 ").gsub(/ばね|バネ/, " スプリング ")
    end

    def tokenize(text)
      text.scan(/[ァ-ヶー]{2,}|[一-龥々]{2,}|[a-z][a-z0-9_-]+/).uniq - GENERIC
    end
  end
  private_constant :Terms
end
