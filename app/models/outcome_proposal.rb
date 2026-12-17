class OutcomeProposal
  class Incomplete < StandardError; end

  attr_reader :versions, :texts, :token, :display_order, :recorder_name, :result_input, :proposed_result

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
    token = OutcomeSource.issue_polished(record, membership, versions,
                                         order: order, result_input: fields[:result_input])
    new(versions, token, membership, fields: fields, order: order)
  end

  def self.restore(record, membership, fields)
    token = fields[:preview_token]
    ids, originals, order, result_input = OutcomeSource.read(record, membership, token)
    versions = OutcomeSource.select_versions(record, ids, current: false)
    if originals.nil?
      originals = fields[:originals] == "1"
      token = OutcomeSource.issue(record, membership, versions, originals: originals)
    end
    draft = fields.merge(result_input: result_input) unless originals
    new(versions, token, membership, fields: draft, order: order)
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
    @result_input = fields&.[](:result_input)
    @proposed_result = fields[:proposed_result] if @result_input
  end

  def originals?
    @originals
  end

  def source_ids
    versions.map(&:id)
  end

  def verify_selection!(selected_ids, input)
    raise OutcomeSource::InvalidSelection unless matches_selection?(selected_ids, input)
  end

  def matches_selection?(selected_ids, input)
    return false unless originals? || result_input == input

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
    passages.unshift([ proposed_result, recorder_name ]) if result_input
    OutcomeParagraph.compose(passages)
  end

  def body
    raise Incomplete, "今回の対応・結果の掲載文を入力してください。" if result_input && proposed_result.blank?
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
