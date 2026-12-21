# A citation links two records, but only a continuation shares a card.
# Filter before choosing each card. Its history can still show the other public
# consultations in the same team, including those outside the current filter.
class RecordListThreads
  KEY = "COALESCE(records.consultation_thread_id, records.id)".freeze
  private_constant :KEY

  def self.representative_ids(matches, preferred_id: nil)
    ranked = matches.select("DISTINCT ON (#{KEY}) records.id").order(Arel.sql(KEY))
    ranked = ranked.in_order_of(:id, [ preferred_id ], filter: false) if preferred_id
    ranked.order(created_at: :desc, id: :desc)
  end

  def initialize(team, records)
    cards = records.select(&:consultation?)
    rows = (cards + related_records(team, cards)).uniq(&:id)
    @sources = rows.index_by(&:id)
    @threads = rows.group_by(&:consultation_thread_key)
    @counts = ConsultationResolution.where(record_id: rows.select(&:completed?).map(&:id)).group(:record_id).count
  end

  def history(record)
    group = @threads.fetch(record.consultation_thread_key, [])
    return [] if group.size < 2

    group.sort_by { |row| [ row.created_at, row.id ] }.reverse
  end

  def source(record)
    @sources[record.quoted_record_id]
  end

  def solved_count(record)
    @counts.fetch(record.id, 0)
  end

  private

  # No full entries, attachments, or drafts are needed for the collapsed history.
  def related_records(team, cards)
    keys = cards.map(&:consultation_thread_key)
    parents = cards.filter_map(&:consultation_thread_id) | cards.filter_map(&:quoted_record_id)
    visible = team.records.where(origin: "consultation", status: %w[open completed])
    visible.where(consultation_thread_id: keys).or(visible.where(id: parents))
           .select(:id, :title, :origin, :status, :created_at, :consultation_thread_id)
  end
end
