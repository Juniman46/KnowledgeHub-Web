# The recorder's optional input is a separate source in the single AI request.
# It isn't a published progress note and has no EntryVersion of its own.
class ConsultationPolishing
  def initialize(record, membership, versions, result_input)
    @record = record
    @membership = membership
    @versions = versions
    @result_input = result_input
  end

  def review
    texts = @versions.map(&:body)
    texts << @result_input if @result_input
    TextPolisher.review(texts: texts, membership: @membership, consultation: @record)
  end

  def context
    [ "consultation", @membership.id, @record.id, @versions.map(&:id), @result_input ]
  end

  def speakers
    names = OutcomeSignatures.for_versions(@versions)
    speakers = @versions.map { |version| names.speaker(version) }
    speakers << names.signature(@membership.user.display_name, @membership.id) if @result_input
    speakers
  end

  def proposal(review, texts)
    fields = { proposed_texts: texts.first(@versions.size), result_input: @result_input }
    fields[:proposed_result] = texts.fetch(@versions.size) if @result_input
    OutcomeProposal.polished(@record, @membership, @versions, fields, order: review.display_order(@versions))
  end
end
