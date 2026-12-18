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
    new(versions, token)
  end

  def self.polished(record, membership, versions, fields, order:)
    summary = OutcomeSummary.build(record, membership, versions, fields, order)
    token = OutcomeSource.issue_polished(record, membership, versions, summary)
    new(versions, token, summary: summary)
  end

  def self.restore(record, membership, fields)
    token = fields[:preview_token]
    ids, summary = OutcomeSource.read(record, membership, token)
    versions = OutcomeSource.select_versions(record, ids, current: false)
    summary&.verify!(record, membership, versions, fields)
    new(versions, token, summary: summary)
  end

  def self.source_label(version, name = OutcomeSource.speaker(version))
    kind = version.entry.kind == "reply" ? "仲間の返信" : "対応メモ"
    "#{name}（#{kind}）"
  end

  def initialize(versions, token, summary: nil)
    @summary = summary
    fields = summary&.fields || {}
    @versions = versions
    @texts = fields.fetch(:proposed_texts) { versions.map(&:body) }
    @token = token
    @display_order = fields.fetch(:order) { versions.each_index.to_a }
    @signatures = OutcomeSignatures.for_versions(versions)
    @recorder_name = fields[:recorder_name]
    @result_input = fields[:result_input]
    @proposed_result = fields[:proposed_result]
  end

  def originals?
    @summary.nil?
  end

  def evidence
    @summary.fields.fetch(:parts)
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
    fields = @summary.fields
    index = fields[:lead_index]
    passages = (display_order - [ index ]).map { |i| passage(i) }
    OutcomeParagraph.compose(passages, lead: lead_passage(index), result: fields[:result_confirmed])
  end

  def body
    raise Incomplete, "今回の対応・結果の掲載文を入力してください。" if result_input && proposed_result.blank?
    raise Incomplete, "各発言の掲載文を入力してください。" unless complete_texts?
    return preview_body unless originals?

    versions.zip(texts).map { |version, text| "#{self.class.source_label(version)}\n#{text}" }.join("\n\n")
  end

  def capture!(outcome)
    if @summary
      @summary.check_version!(outcome.record.reload)
      outcome.update!(summary_evidence: @summary.metadata)
    end
    OutcomeSource.capture!(outcome, source_ids, adopted_texts: texts)
  end

  def matches?(outcome)
    outcome.summary_evidence == @summary&.metadata && OutcomeSource.matches?(outcome, source_ids, adopted_texts: texts)
  end

  private

  def lead_passage(index)
    return [ proposed_result, recorder_name, "result" ] if result_input

    passage(index) if index
  end

  def passage(index)
    [ texts.fetch(index), speaker_at(index), versions.fetch(index).entry.kind ]
  end

  def complete_texts?
    texts.size == versions.size && texts.all? { |text| text.is_a?(String) && text.present? }
  end
end
