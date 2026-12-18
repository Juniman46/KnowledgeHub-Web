module Issue10Demo
  RECORDS = [
    {
      title: "フットバーの交換窓口",
      category: "設備・備品",
      origin: "consultation",
      created_day: 2,
      updated: [ 6, 12 ],
      original: "フットバーの留め具がゆるみました。交換部品はどこに問い合わせればよいですか？",
      outcome: "型番を購入店に伝え、交換部品の注文窓口を確認しました。",
      outcome_day: 5,
      addendum: "同じ型番の別の器具でも、購入店から部品の在庫を案内してもらえました。"
    },
    {
      title: "タオル棚の扉が閉まらない",
      category: "設備・備品",
      origin: "consultation",
      created_day: 3,
      updated: [ 7 ],
      original: "受付横のタオル棚の扉が閉まりません。予備の留め具はどこにありますか？"
    },
    {
      title: "ヨガマット貸出のご案内",
      category: "お客様対応",
      origin: "direct_share",
      created_day: 4,
      updated: [ 6, 17 ],
      outcome: "体験レッスンには受付で貸出用マットを渡すと、初めての方にも伝わりやすくなりました。",
      outcome_day: 4
    },
    {
      title: "キッズ体験の持ち物",
      category: "お客様対応",
      origin: "consultation",
      created_day: 5,
      updated: [ 5 ],
      original: "キッズ体験の予約時に、飲み物と動きやすい服以外に何を案内しますか？"
    }
  ].freeze

  def self.load!
    viewer = create_user("issue10-member@example.test", "確認スタッフ", "LocalDemoIssue10-Only!")

    viewer.with_lock do
      author = create_user("issue10-author@example.test", "投稿スタッフ", SecureRandom.hex)
      team = Team.find_or_create_by!(name: "みなとピラティス（検証用）")
      author_membership = add_member(team, author, 1)
      viewer_membership = add_member(team, viewer, 6)

      RECORDS.each do |sample|
        create_record(team, author_membership, viewer_membership, sample)
      end
    end
  end

  def self.create_user(email, name, password)
    User.find_or_create_by!(email: email) do |user|
      user.assign_attributes(display_name: name, password: password, email_verified_at: demo_time(1))
    end
  end

  def self.add_member(team, user, joined_day)
    team.memberships.active.find_or_create_by!(user: user) do |membership|
      membership.role = "member"
      membership.joined_at = demo_time(joined_day)
    end
  end

  def self.create_record(team, author, viewer, sample)
    record = find_or_create_record(team, author, sample)
    category = Category.find_by!(team_id: nil, name: sample.fetch(:category))
    record.record_categories.find_or_create_by!(category: category, is_primary: true)
    create_entries(record, viewer, sample)
  end

  def self.find_or_create_record(team, author, sample)
    team.records.find_or_create_by!(title: sample.fetch(:title), opened_by_membership: author) do |record|
      record.assign_attributes(
        origin: sample.fetch(:origin),
        status: sample[:outcome] ? "completed" : "open",
        created_at: demo_time(sample.fetch(:created_day)),
        updated_at: demo_time(*sample.fetch(:updated))
      )
    end
  end

  def self.create_entries(record, viewer, sample)
    author = record.opened_by_membership
    original = sample[:original] || sample.fetch(:outcome)
    create_entry(record, author, "original", original, record.created_at)
    if sample[:outcome]
      create_entry(record, author, "outcome", sample.fetch(:outcome), demo_time(sample.fetch(:outcome_day)))
    end
    create_entry(record, viewer, "addendum", sample.fetch(:addendum), record.updated_at) if sample[:addendum]
  end

  def self.create_entry(record, author, kind, body, published_at)
    entry = record.record_entries.find_or_create_by!(kind: kind) do |item|
      item.author_membership = author
      item.author_name = author.user.display_name
      item.published_at = published_at
    end
    entry.entry_versions.find_or_create_by!(version_no: 1) do |version|
      version.body = body
      version.editor_membership = author
    end
  end

  def self.demo_time(day, hour = 9)
    Time.zone.local(2026, 12, day, hour)
  end
end

Issue10Demo.load!
