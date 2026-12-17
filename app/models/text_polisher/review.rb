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

    # Keep source order for evidence. In the published paragraph only, lead
    # with the owner's observed result, never a colleague's suggested action.
    def display_order(versions)
      order = versions.each_index.to_a
      lead = order.reverse.find do |index|
        versions[index].entry.kind == "progress" && @sources[index].any? { |part| result?(part) }
      end
      lead ? [ lead ] | order : order
    end

    private

    def verify_answers!(answers, supplements)
      raise InvalidAnswer unless answers.keys.sort == questions.map(&:key).sort

      allowed = questions.filter_map { |question| question.key if question.options.key?("custom") }
      raise InvalidAnswer unless (supplements.keys - allowed).empty?
    end

    def result?(part)
      return false if part[:omitted]

      headings = Array(part[:headings])
      headings.intersect?(%w[found status]) && !headings.include?("advice")
    end
  end
end
