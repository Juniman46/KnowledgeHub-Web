class TextPolisher
  class Clarification
    BATTERY = /(?:乾|充|ボタン)?電池(?:を|は)?(?:入れ|いれ)(?:替え|換え|かえ|直し|なおし)(?=た|ました|て)/
    EXPLICIT = /(?:同じ|元の|新しい|新品の?)(?:乾|充|ボタン)?電池|新品に(?:交換|替え|変え)/
    NOT_REPLACED = /未交換|交換(?:は|を)?(?:まだ)?して(?:い?ない|い?ません)|交換しておりません/
    NON_ACTION = /[？?]|てはどう|たらどう|ください|しませんか|予定|つもり|てみたら[。！]?\s*\z|しましょう|かもしれ|た方が|たほうが/
    ACTOR = /(?:誰か|だれか|その人)(?=が|は)/
    AFTER_CONSULTATION = /(?:相談し|相談して|確認後|連絡し)、/
    PRONOUN = /(?:それ|これ|そちら|こちら)(?=を|に|の|が|は)/
    ACTION = /(?:\A|、)([^\s、。！？がはを]{1,15}を(?:変更し|変え|点検し|確認し|調整し|交換し|清掃し|修理し|再起動し))(?:ました|た)。?\s*\z/
    KEEP = { "keep" => "わからない（補わない）" }.freeze
    ACTORS = { "author" => "発言した本人", "staff" => "担当スタッフ", "customer" => "お客様" }.freeze
    BATTERIES = { "same" => "同じ電池を入れ直した", "new" => "新品の電池に交換した" }.freeze
    PROMPTS = { "actor" => "誰が対応しましたか？", "object" => "何を対象にしましたか？",
                "battery" => "どの電池を使いましたか？" }.freeze

    attr_reader :location, :original, :kind, :options

    def self.for_part(part, source, source_index, part_index)
      sentence = part.fetch(:original)
      return [] if NON_ACTION.match?(sentence) || Array(part[:headings]).include?("advice")
      return [] if /(?:していない|していません|しなかった|しませんでした)。?\s*\z/.match?(sentence)

      flags = part.fetch(:ambiguities) - [ "battery" ]
      flags = (flags - [ "object" ]) + [ "battery" ] if unclear_battery?(sentence, source)
      flags.map { |kind| new([ source_index, part_index ], part, kind) }
    end

    def self.unclear_battery?(sentence, source)
      # A later recommendation to buy a new battery says nothing about the one used before.
      BATTERY.match?(sentence) && !EXPLICIT.match?(sentence) && !NOT_REPLACED.match?(source)
    end
    private_class_method :unclear_battery?

    def initialize(location, part, kind)
      @location = location
      @kind = kind
      @original = part.fetch(:original)
      @options = choices(part.fetch(:candidates)).merge(KEEP)
    end

    def source_index
      location.first
    end

    def key
      [ *location, kind ].join("_")
    end

    def prompt
      action = original[ACTION, 1] if kind == "actor"
      return "#{action}たのは誰ですか？" if action && !PRONOUN.match?(action)

      PROMPTS.fetch(kind)
    end

    def answer(value, extra)
      raise Review::InvalidAnswer unless options.key?(value)
      return if value == "keep"
      return custom_label(extra) if value == "custom"
      return value if kind == "battery"

      value == "author" ? "私" : options.fetch(value)
    end

    def self.apply(group, answers, supplements)
      choices = group.to_h { |q| [ q.kind, q.answer(answers[q.key], supplements[q.key]) ] }
      complete(group.first.original, choices)
    end

    def self.complete(sentence, choices)
      sentence = clarify_battery(sentence, choices["battery"]) if choices["battery"]
      sentence = clarify_object(sentence, choices["object"]) if choices["object"]
      choices["actor"] ? clarify_actor(sentence, choices["actor"]) : sentence
    end

    def self.clarify_battery(sentence, choice)
      # Preserve the original verb ending (e.g. たら, て, ました) and the result.
      sentence.sub(BATTERY) do |match|
        battery = match[/.*電池/]
        choice == "same" ? "同じ#{battery}を入れ直し" : "新品の#{battery}に交換し"
      end
    end

    def self.clarify_object(sentence, object)
      return sentence.sub(PRONOUN) { object } if PRONOUN.match?(sentence)
      return "#{object}を#{sentence}" if sentence.match?(/\A(?:交換|修理|確認|点検|調整|清掃|変更|再起動|取り付け)/)

      "対象は#{object}です。#{sentence}"
    end

    def self.clarify_actor(sentence, actor)
      return sentence.sub(ACTOR) { actor } if ACTOR.match?(sentence)
      return sentence.sub(AFTER_CONSULTATION) { |prefix| "#{prefix}#{actor}が" } if AFTER_CONSULTATION.match?(sentence)

      sentence.match?(/[がは]/) ? "担当は#{actor}です。#{sentence}" : "#{actor}が#{sentence}"
    end

    private_class_method :complete, :clarify_battery, :clarify_object, :clarify_actor

    private

    def choices(candidates)
      case kind
      when "battery" then BATTERIES
      when "actor" then ACTORS.merge("custom" => "役割を入力する")
      when "object"
        candidates.each_with_index.to_h { |word, i| [ "option#{i}", word ] }.merge("custom" => "対象を入力する")
      end
    end

    def custom_label(value)
      label = value.to_s.strip
      raise Review::InvalidAnswer if label.blank? || label.length > 30 || label.match?(/[\p{Cc}\p{Cf}<>@。！？]/)

      label
    end
  end
end
