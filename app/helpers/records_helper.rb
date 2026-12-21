module RecordsHelper
  labels = TextPolisher::SectionPlan::LABELS.values
  OUTCOME_HEADINGS = (1..labels.length).flat_map do |size|
    labels.combination(size).map { |parts| "■ #{parts.join('・')}" }
  end.push(TextPolisher::SectionPlan::UNCLASSIFIED_HEADING).freeze
  private_constant :OUTCOME_HEADINGS

  def record_time(timestamp, **)
    local = timestamp.in_time_zone("Tokyo")
    label = @team&.trial? ? trial_time_label(local) : local.strftime("%Y-%m-%d %H:%M")
    tag.time label, datetime: timestamp.iso8601, **
  end

  def trial_time_label(local)
    now = Time.current.in_time_zone("Tokyo")
    return "たった今" if (now - local).between?(0, 59)

    case (now.to_date - local.to_date).to_i
    when 0 then local.strftime("今日 %H:%M")
    when 1 then local.strftime("昨日 %H:%M")
    else local.strftime("%-m/%-d %H:%M")
    end
  end

  def record_display_title(record, keyword: nil)
    return record_list_text(record.title, keyword) unless record.trial_sample_id == "plant"

    phrases = %w[観葉植物 好評です🌿]
    parts = record.title.split(/(観葉植物|好評です🌿)/).map do |text|
      phrases.include?(text) ? tag.span(text, class: "guided-trial-plant-word") : text
    end
    safe_join(parts)
  end

  def trial_epilogue_comment(entry, scene)
    body = entry.latest_version.body
    return body if entry.author_membership_id == @membership.id

    phrase = scene == "plant" ? "毎朝、葉っぱ拭いてる" : "ユイちゃんの分は先に確保しとくわ"
    before, match, after = body.partition(phrase)
    return body if match.empty?

    safe_join([ before, tag.span(match, data: { trial_marker: scene }), after ])
  end

  def trial_terminology_explained?
    @team.trial_terminology_explained_at? || trial_rings_source_id.present? ||
      (session[:trial_practice_rings_record_id].present? &&
        session[:trial_practice_rings_record_id] == @team.trial_sample("elephant")&.id)
  end

  def trial_ring_card_outcome(record)
    return unless record.trial_sample_id == "rings"

    record.outcome_entry if record.outcome_entry&.ai_summary?
  end

  def trial_practice_path(record, source: nil)
    options = record_list_options.merge(trial_return: source&.id).compact
    return team_record_path(@team, record, options) if record.completed?

    new_team_record_outcome_path(@team, record, options)
  end

  def record_status_label(record)
    return "相談中" unless record.completed?

    record.direct_share? ? "共有" : "完結済み"
  end

  def record_body_label(record)
    record.direct_share? ? "共有内容" : "対応結果"
  end

  def record_reaction_label(record)
    record.direct_share? ? "いいね" : "助かった"
  end

  def record_addendum_label(record)
    record.direct_share? ? "コメント" : "追記"
  end

  # The association is preloaded newest first. Read conversations oldest first without another query.
  def displayed_addenda(record, entries)
    record.direct_share? ? entries.to_a.reverse : entries
  end

  def original_entry_heading(record, entry)
    return "投稿時の本文" unless entry.kind == "outcome"

    record.direct_share? ? "共有時の本文" : "対応結果を確定した時の本文"
  end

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
