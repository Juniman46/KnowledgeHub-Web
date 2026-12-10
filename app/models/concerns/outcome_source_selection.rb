module OutcomeSourceSelection
  def options(record)
    entries = record.record_entries.where(kind: %w[reply progress]).order(:published_at, :id)
    entries.preload(latest_version: :entry).filter_map(&:latest_version)
  end

  def select_versions(record, ids, current: true)
    requested = normalize_ids(ids)
    return [] if requested.empty?

    versions = if current
                 options(record).select { |version| requested.include?(version.id) }
               else
                 historical_versions(record, requested)
               end
    raise OutcomeSource::InvalidSelection unless versions.size == requested.size

    versions
  end

  def issue(record, membership, versions)
    verifier.generate(versions.map(&:id), purpose: source_purpose(record, membership))
  end

  def read(record, membership, token)
    ids = verifier.verified(token, purpose: source_purpose(record, membership)) if token.is_a?(String)
    raise OutcomeSource::InvalidSelection unless ids.is_a?(Array) && ids.present?

    ids
  end

  def speaker(version)
    version.correction_author_name.presence || version.entry.author_name
  end

  private

  def historical_versions(record, ids)
    entries = record.record_entries.where(kind: %w[reply progress])
    EntryVersion.where(entry: entries, id: ids).preload(:entry).in_order_of(:id, ids).to_a
  end

  def normalize_ids(ids)
    requested = Array(ids).reject { |id| id == "" }.map { |id| Integer(id.to_s, 10, exception: false) }
    raise OutcomeSource::InvalidSelection if requested.include?(nil) || requested.uniq != requested

    requested
  end

  def verifier
    Rails.application.message_verifier(:outcome_sources)
  end

  def source_purpose(record, membership)
    "record/#{record.id}/membership/#{membership.id}"
  end
end
