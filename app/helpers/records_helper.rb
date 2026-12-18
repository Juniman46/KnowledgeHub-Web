module RecordsHelper
  labels = TextPolisher::SectionPlan::LABELS.values
  OUTCOME_HEADINGS = (1..labels.length).flat_map do |size|
    labels.combination(size).map { |parts| "■ #{parts.join('・')}" }
  end.push(TextPolisher::SectionPlan::UNCLASSIFIED_HEADING).freeze
  private_constant :OUTCOME_HEADINGS

  def summary_original_version(record, evidence)
    original = record.original_entry
    version_id = evidence.fetch("original_version_id")
    return original.latest_version if original.latest_version&.id == version_id

    original.entry_versions.find_by(id: version_id)
  end

  def marked_outcome_source(text, indexes)
    selected = indexes.to_set
    parts = TextPolisher::SectionPlan.sources([ text ]).first.fetch(:parts)
    safe_join(parts.map do |part|
      body = part.fetch(:text)
      selected.include?(part.fetch(:part_index)) ? tag.mark(body) : body
    end)
  end

  def record_list_text(text, keyword)
    return text if keyword.blank?

    # Escape both ordinary text and highlighted fragments. All search input is literal.
    parts = text.split(/(#{Regexp.escape(keyword)})/i)
    safe_join(parts.map.with_index { |part, i| i.odd? ? tag.mark(part) : part })
  end

  def formatted_outcome_body(body, summary: false)
    lines = body.to_s.lines.map do |line|
      if summary && OutcomeParagraph::HEADINGS.include?(line.chomp)
        tag.strong(line, class: "outcome-summary-heading")
      elsif OUTCOME_HEADINGS.include?(line.chomp)
        tag.strong(line, class: "record-text-heading")
      else
        line
      end
    end
    tag.p(safe_join(lines), class: "consultation-body")
  end
end
