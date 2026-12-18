# The browser echoes the read-only fields for comparison only. The signed
# snapshot is authoritative, including who said what and the question version.
class OutcomeSummary
  attr_reader :fields

  def initialize(fields)
    @fields = fields.deep_symbolize_keys
  end

  def self.build(record, membership, versions, fields, order)
    data = fields.merge(signatures(membership, versions), order: order)
    data[:original_version_id] ||= record.original_entry.displayed_version.id
    data[:parts] ||= TextPolisher::SectionPlan.sources(versions.map(&:body)).map { |s| s[:parts].each_index.to_a }
    new(data)
  end

  def self.signatures(membership, versions)
    names = OutcomeSignatures.for_versions(versions)
    { speakers: versions.map { |v| names.speaker(v) },
      recorder_name: names.signature(membership.user.display_name, membership.id) }
  end

  def verify!(record, membership, versions, submitted)
    check_version!(record)
    signatures = fields.slice(:speakers, :recorder_name)
    raise OutcomeSource::InvalidSelection unless signatures == self.class.signatures(membership, versions)
    raise OutcomeSource::InvalidSelection unless same_texts?(submitted)
  end

  def metadata
    fields.slice(:original_version_id, :parts, :result_input, :proposed_result, :recorder_name).stringify_keys
  end

  def check_version!(record)
    current = record.original_entry&.displayed_version&.id
    raise OutcomeSource::InvalidSelection unless current && current == fields.fetch(:original_version_id)
  end

  private

  def same_texts?(submitted)
    proposed = Array(submitted[:proposed_texts]) + [ submitted[:proposed_result] ]
    signed = fields.fetch(:proposed_texts) + [ fields[:proposed_result] ]
    proposed.size == signed.size && proposed.zip(signed).all? { |left, right| normalize(left) == normalize(right) }
  end

  def normalize(text)
    text&.gsub(/\r\n?/, "\n")
  end
end
