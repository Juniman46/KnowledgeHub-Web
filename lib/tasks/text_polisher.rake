namespace :text_polisher do
  desc "Prune daily text polishing quotas older than the JST retention period"
  task prune_daily_quotas: :environment do
    removed = TextPolisher::DailyQuota.prune!
    puts "Deleted #{removed} old text polishing quota records."
  end
end
