class OutcomeProposal
  class Incomplete < StandardError; end

  attr_reader :versions, :texts, :token, :display_order, :recorder_name, :result_text

  def self.selected_versions(record, selected_ids)
    versions = OutcomeSource.select_versions(record, selected_ids)
    raise Incomplete, "使いたい対応メモか返信を選んでください。" if versions.empty?

    versions
  end

  def self.originals(record, membership, versions)
    token = OutcomeSource.issue(record, membership, versions, originals: true)
    new(versions, token, membership)
  end

  def self.polished(record, membership, versions, fields, order:)
    token = OutcomeSource.issue(record, membership, versions, originals: false, order: order)
    new(versions, token, membership, fields: fields, order: order)
  end

  def self.restore(record, membership, fields)
    token = fields[:preview_token]
    ids, originals, order = OutcomeSource.read(record, membership, token)
    versions = OutcomeSource.select_versions(record, ids, current: false)
    if originals.nil?
      originals = fields[:originals] == "1"
      token = OutcomeSource.issue(record, membership, versions, originals: originals)
    end
    new(versions, token, membership, fields: originals ? nil : fields, order: order)
  end

  def self.source_label(version, name = OutcomeSource.speaker(version))
    kind = version.entry.kind == "reply" ? "仲間の返信" : "対応メモ"
    "#{name}（#{kind}）"
  end

  def initialize(versions, token, membership, fields: nil, order: nil)
    @versions = versions
    @texts = fields ? Array(fields[:proposed_texts]) : versions.map(&:body)
    @token = token
    @originals = fields.nil?
    @display_order = order || versions.each_index.to_a
    @signatures = OutcomeSignatures.for_versions(versions)
    @recorder_name = @signatures.signature(membership.user.display_name, membership.id)
    @result_text = fields&.[](:result_text)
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

  def speaker_at(index)
    @signatures.speaker(versions.fetch(index))
  end

  def label_for(version)
    self.class.source_label(version, @signatures.speaker(version))
  end

  def preview_body
    passages = display_order.map { |index| [ texts[index], speaker_at(index) ] }
    OutcomeParagraph.compose([ [ result_text, recorder_name ], *passages ])
  end

  def body
    raise Incomplete, "各発言の掲載文を入力してください。" unless complete_texts?
    return preview_body unless originals?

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
