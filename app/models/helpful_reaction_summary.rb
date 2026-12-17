class HelpfulReactionSummary
  def initialize(record_ids, membership)
    @entries = {}
    @totals = Hash.new(0)
    counts(record_ids, membership).each do |record_id, entry_id, count, reacted|
      @entries[entry_id] = [ count, reacted ]
      @totals[record_id] += count
    end
  end

  def for_entry(entry)
    @entries.fetch(entry.id, [ 0, false ])
  end

  def total(record)
    @totals[record.id]
  end

  private

  def counts(record_ids, membership)
    reacted = Arel.sql("BOOL_OR(helpful_reactions.membership_id = ?)", membership.id)
    HelpfulReaction.joins(:record_entry).where(record_entries: { record_id: record_ids })
                   .group("record_entries.record_id", :record_entry_id)
                   .pluck("record_entries.record_id", :record_entry_id, Arel.sql("COUNT(*)"), reacted)
  end
end
