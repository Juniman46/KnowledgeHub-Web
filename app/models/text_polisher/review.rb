class TextPolisher
  # The provider is used once. Every answer is applied to its exact source and
  # part, on this server. Never accept a second set of snippets from the client.
  class Review
    class Expired < Error
      MESSAGE = "確認内容が変わったか、有効期限が切れました。本文を確認してください。".freeze
    end

    class InvalidAnswer < StandardError; end

    def initialize(sources)
      @sources = sources
    end

    def self.restore(token, context)
      data = verifier.verified(token, purpose: purpose(context)) if token.is_a?(String)
      raise Expired unless data

      new(data.map { |parts| parts.map(&:symbolize_keys) })
    end

    def sign(context)
      self.class.verifier.generate(@sources, purpose: self.class.purpose(context), expires_in: 1.hour)
    end

    def self.verifier
      Rails.application.message_verifier(:polishing_review)
    end

    def self.purpose(context)
      Digest::SHA256.hexdigest(context.to_json)
    end

    # Only the speaker can clarify a missing fact. Keep the exact sentence
    # and its lock in the signed review, including local battery checks.
    def only_confirm_sources(indices)
      restricted = @sources.map(&:dup)
      questions.each do |question|
        source, part = question.location
        next if indices.include?(source)

        restricted[source][part] = @sources[source][part].merge(text: question.original, locked: true)
      end
      self.class.new(restricted)
    end

    # Never publish a partial lead. Even a sentence without known condition
    # words can qualify or reverse the apparent outcome of the preceding one.
    def preserve_lead(index)
      return self unless index

      complete = @sources.dup
      complete[index] = @sources.fetch(index).map do |part|
        part[:omitted] ? part.merge(omitted: false, text: part.fetch(:original)) : part
      end
      self.class.new(complete)
    end

    def evidence
      @sources.map { |parts| parts.each_index.reject { |index| parts[index][:omitted] } }
    end

    def questions
      @questions ||= @sources.flat_map.with_index do |parts, source|
        original = parts.pluck(:original).join
        parts.flat_map.with_index do |part, index|
          next [] if part[:omitted] || part[:locked]

          Clarification.for_part(part, original, source, index)
        end
      end
    end

    def texts
      resolve(questions.to_h { |question| [ question.key, "keep" ] }, {})
    end

    def resolve(answers, supplements)
      verify_answers!(answers, supplements)

      result = @sources.map { |parts| parts.pluck(:text) }
      questions.group_by(&:location).each do |(source, part), group|
        result[source][part] = Clarification.apply(group, answers, supplements)
      end
      result.map(&:join)
    end

    def result_confirmed?(index)
      index.present? && OutcomeStatus.confirmed?(@sources.fetch(index))
    end

    private

    def verify_answers!(answers, supplements)
      raise InvalidAnswer unless answers.keys.sort == questions.map(&:key).sort

      allowed = questions.filter_map { |question| question.key if question.options.key?("custom") }
      raise InvalidAnswer unless (supplements.keys - allowed).empty?
    end
  end
end
