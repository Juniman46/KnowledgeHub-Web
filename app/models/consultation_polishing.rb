# The question is context, never an additional statement for publication.
class ConsultationPolishing
  attr_reader :record, :original

  def initialize(record, membership, versions, result_input)
    @record = record
    @membership = membership
    @versions = versions
    @result_input = result_input
    @original = record.original_entry&.displayed_version
  end

  def review
    raise TextPolisher::InvalidInput if original&.body.blank?

    texts = @versions.map(&:body)
    texts << @result_input if @result_input
    plan = TextPolisher.review(texts: texts, membership: @membership, consultation: self)
    plan.preserve_lead(lead_index).only_confirm_sources(own_indices)
  end

  def context
    [ "consultation-summary-v4", @membership.id, record.id, @versions.map(&:id), @result_input, original&.id ]
  end

  def input(sources)
    tagged = sources.map do |source|
      version = @versions[source.fetch(:source_index)]
      source.merge(kind: version ? version.entry.kind : "result")
    end
    { consultation: original.body, sources: tagged }
  end

  # Re-read both the permissions and the exact versions after quota reservation.
  def current?
    ApplicationRecord.uncached do
      current, = ConsultationAccess.current_completion(record, @membership)
      current && current.original_entry&.displayed_version == original &&
        OutcomeSource.select_versions(current, @versions.map(&:id)) == @versions
    end
  rescue OutcomeSource::InvalidSelection
    false
  end

  def speakers
    names = OutcomeSignatures.for_versions(@versions)
    speakers = @versions.map { |version| names.speaker(version) }
    speakers << names.signature(@membership.user.display_name, @membership.id) if @result_input
    speakers
  end

  def proposal(review, texts)
    lead = lead_index
    fields = { proposed_texts: texts.first(@versions.size), result_input: @result_input,
               original_version_id: original.id, parts: review.evidence,
               lead_index: lead, result_confirmed: review.result_confirmed?(lead) }
    fields[:proposed_result] = texts.fetch(@versions.size) if @result_input
    OutcomeProposal.polished(record, @membership, @versions, fields, order: @versions.each_index.to_a)
  end

  private

  # A later update can supersede an earlier success.
  def lead_index
    @result_input ? @versions.size : @versions.rindex { |version| version.entry.kind == "progress" }
  end

  def own_indices
    indices = @versions.each_index.select { |i| @versions[i].entry.author_membership_id == @membership.id }
    indices << @versions.size if @result_input
    indices
  end
end
