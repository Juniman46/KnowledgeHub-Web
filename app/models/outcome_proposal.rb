class OutcomeProposal
  class Incomplete < StandardError; end

  attr_reader :versions, :texts, :token

  def self.prepare(record, membership, selected_ids, originals: false)
    versions = OutcomeSource.select_versions(record, selected_ids)
    raise Incomplete, "使いたい対応メモか返信を選んでください。" if versions.empty?

    originals_text = versions.map(&:body)
    texts = if originals
              originals_text
            else
              TextPolisher.generate(texts: originals_text, membership: membership, consultation: record)
            end
    token = OutcomeSource.issue(record, membership, versions, originals: originals)
    new(versions, texts, token, originals: originals)
  end

  def self.restore(record, membership, fields)
    token = fields[:preview_token]
    ids, originals = OutcomeSource.read(record, membership, token)
    versions = OutcomeSource.select_versions(record, ids, current: false)
    if originals.nil?
      originals = fields[:originals] == "1"
      token = OutcomeSource.issue(record, membership, versions, originals: originals)
    end
    texts = originals ? versions.map(&:body) : (fields[:proposed_texts] || [])
    new(versions, texts, token, originals: originals)
  end

  def self.source_label(version)
    kind = version.entry.kind == "reply" ? "仲間の返信" : "対応メモ"
    "#{OutcomeSource.speaker(version)}（#{kind}）"
  end

  def initialize(versions, texts, token, originals:)
    @versions = versions
    @texts = texts
    @token = token
    @originals = originals
  end

  def originals?
    @originals
  end

  def source_ids
    versions.map(&:id)
  end

  def verify_selection!(selected_ids)
    raise OutcomeSource::InvalidSelection unless matches_selection?(selected_ids)
  end

  def matches_selection?(selected_ids)
    source_ids.map(&:to_s).sort == selected_ids.sort
  end

  def current?(options)
    (source_ids - options.map(&:id)).empty?
  end

  def body
    raise Incomplete, "各発言の掲載文を入力してください。" unless complete_texts?

    versions.zip(texts).map { |version, text| "#{self.class.source_label(version)}\n#{text}" }.join("\n\n")
  end

  def capture!(outcome)
    OutcomeSource.capture!(outcome, source_ids, adopted_texts: texts)
  end

  def matches?(outcome)
    OutcomeSource.matches?(outcome, source_ids, adopted_texts: texts)
  end

  private

  def complete_texts?
    texts.size == versions.size && texts.all? { |text| text.is_a?(String) && text.present? }
  end
end
