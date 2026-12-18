# Read-only projection of an adopted summary. Never infer speakers from prose or
# change a saved version. Unrecognised passages stay visible, including old exceptions.
class RecordListSummary
  SEPARATOR = "\n\n【補足】\n".freeze
  private_constant :SEPARATOR
  attr_reader :heading, :body, :supplements, :speakers

  def self.for_records(records)
    entries = records.filter_map(&:summary_entry).select(&:ai_summary?)
    sources = sources_by_outcome(entries)
    entries.index_with { |entry| new(entry, sources.fetch(entry.id, [])) }
  end

  # Only fetch the adopted text and snapshot identity for entries with a supplement.
  # Joining in one query avoids loading all reply versions for every card.
  def self.sources_by_outcome(entries)
    ids = entries.select { |entry| entry.latest_version&.body&.include?(SEPARATOR) }.map(&:id)
    OutcomeSource.joins(source_version: :entry).where(outcome_id: ids).order(:position)
                 .pluck(:outcome_id, :speaker_name, "record_entries.author_membership_id", :adopted_text,
                        "record_entries.kind").group_by(&:first)
  end
  private_class_method :sources_by_outcome

  def initialize(entry, sources)
    @body = entry.latest_version&.body.to_s
    @supplements = []
    @speakers = []
    header, _, text = body.partition("\n")
    return unless %w[【結果】 【現状】].include?(header) && text.present?

    @heading = header
    @body, _, extra = text.partition(SEPARATOR)
    split_notes(extra, entry, sources) if extra.present?
  end

  private

  def signed_passages(entry, sources)
    signatures = OutcomeSignatures.new(sources.map { |_, name, id, *| [ name, id ] })
    pairs = sources.map { |_, name, id, text, kind| [ text, signatures.signature(name, id), kind ] }
    # Without an explicit result the latest progress note is the lead, not a supplement.
    lead = pairs.rindex { |_, _, kind| kind == "progress" } unless entry.summary_evidence["result_input"]
    pairs.delete_at(lead) if lead
    pairs
  end

  def split_notes(extra, entry, sources)
    known = OutcomeParagraph.supplement_attributions(signed_passages(entry, sources)).to_h
    visible, @supplements = extra.split("\n\n").partition { |note| !known.key?(note) }
    @body = [ body, *visible ].join("\n\n")
    @speakers = supplements.flat_map { |note| known.fetch(note) }.uniq
  end
end
