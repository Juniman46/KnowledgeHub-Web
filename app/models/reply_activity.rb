class ReplyActivity
  def self.from_entries(replies)
    { latest_reply_id: replies.map(&:id).max.to_i,
      latest_reply_version_id: replies.filter_map { |reply| reply.latest_version&.id }.max.to_i }
  end

  def self.for_scope(replies)
    entry_id, version_id = replies.unscope(:order).left_joins(:entry_versions)
                                  .pick(Arel.sql("MAX(record_entries.id)"), Arel.sql("MAX(entry_versions.id)"))
    { latest_reply_id: entry_id.to_i, latest_reply_version_id: version_id.to_i }
  end
end
