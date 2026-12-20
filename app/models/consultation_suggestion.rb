# A proposal for review. Choosing it and publishing it are separate actions.
class ConsultationSuggestion
  def self.available_for?(membership)
    membership&.persisted? && !membership.left_at? && !membership.team.trial? &&
      TextPolisher::Settings.api_key_for(membership).present? && TextPolisher::PolishingPrompt.draft.present?
  end

  def self.local_title(body)
    text = body.to_s.strip.split(/[、。！!\r\n]|(?<=[？?])/, 2).first.to_s.squish
    short = text.sub(/(?:なんやけど|なんですが)\z/, "").presence || text
    start = short.each_grapheme_cluster.take(15).join.presence || "相談"
    return start if short.length <= start.length

    "#{start}…#{short[/[？?]\z/]}"
  end

  def self.call(membership:, title:, body:, allow_ai: true)
    return local_result(title, body) unless allow_ai

    raise TextPolisher::Unavailable unless available_for?(membership)

    draft = TextPolisher.suggest_consultation(membership: membership, body: body)
    { title: title.presence || draft.fetch(:title), body: draft.fetch(:body), ai: true, notice: nil }
  rescue TextPolisher::Error => e
    local_result(title, body, e.message)
  end

  def self.local_result(title, body, notice = nil)
    { title: title.presence || local_title(body), body: body, ai: false, notice: notice }
  end
  private_class_method :local_result
end
