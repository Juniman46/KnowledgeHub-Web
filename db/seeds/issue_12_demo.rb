abort "Development only" unless Rails.env.development?

Team.transaction do
  team = Team.find_or_create_by!(name: "相談投稿の検証チーム（架空）")
  %w[設備・備品 お客様対応].each { |name| Category.find_or_create_by!(team_id: nil, name: name) }
  %w[author reader].each do |role|
    user = User.find_or_create_by!(email: "issue12-#{role}@example.test") do |item|
      item.assign_attributes(display_name: "検証#{role}", password: "LocalDemoIssue12-Only!",
                             email_verified_at: Time.current)
    end
    team.memberships.active.find_or_create_by!(user: user) do |member|
      member.assign_attributes(role: "member", joined_at: Time.current)
    end
  end
  puts "Team URL: /teams/#{team.id}/records"
end
