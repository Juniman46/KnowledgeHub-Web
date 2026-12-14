module RecordsHelper
  labels = TextPolisher::SectionPlan::LABELS.values
  OUTCOME_HEADINGS = (1..labels.length).flat_map do |size|
    labels.combination(size).map { |parts| "■ #{parts.join('・')}" }
  end.push(TextPolisher::SectionPlan::UNCLASSIFIED_HEADING).freeze
  private_constant :OUTCOME_HEADINGS

  def formatted_outcome_body(body)
    lines = body.to_s.lines.map do |line|
      if OUTCOME_HEADINGS.include?(line.chomp)
        tag.strong(line, class: "record-text-heading")
      else
        line
      end
    end
    tag.p(safe_join(lines), class: "consultation-body")
  end
end
