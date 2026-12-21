require "rails_helper"

RSpec.describe "相談の続きと一覧の履歴", type: :request do
  let(:team) { Team.create!(name: "ひなたピラティス") }
  let(:category) { Category.find_or_create_by!(name: "設備・備品", team_id: nil) }
  let(:other) { Category.find_or_create_by!(name: "お客様対応", team_id: nil) }
  let(:member) { join(team) }
  let(:colleague) { join(team) }
  let(:first) do
    record = publish("3番の交換窓口", author: colleague)
    record.complete_consultation!(membership: colleague, body: "点検を依頼しました。")
    record
  end
  let(:second) { publish("3番の異音", source: first) }
  let(:latest) do
    publish("3番の異音が再発", source: second, cat: other, consultation_supplement: "足元から音がします。")
  end

  before do
    post session_path, params: { email: member.user.email, password: member.user.password }
  end

  it "古い相談の更新や表題順に関係なく、最新の投稿だけを表示し、履歴を新しい順でたどれる" do
    latest
    first.touch
    get team_records_path(team), params: { sort: "title" }
    expect(titles).to eq([ latest.title ])
    expect(html.at_css(".record-citation-label").text).to eq("引用あり")
    expect(html.at_css(".consultation-supplement").text).to include("追記", latest.consultation_supplement)
    expect(html.at_css(".consultation-thread-count").text).to include("同じ件の相談 3件", "相談中 2件・完結 1件")
    expect(html.at_css(".consultation-thread details")["open"]).to be_nil
    expect(html.at_css(".consultation-thread summary").text).to include("これまでの相談を見る（2件）")
    expect(links.map(&:text).map(&:strip)).to eq([ second.title, first.title ])
    expect(html.css(".consultation-thread time").length).to eq(2)
    expect(html.at_css(".record-citation-link")).to be_nil
  end

  it "絞り込み後の最新の一致を表示し、ほかの記録の詳細からも同じ絞り込みと履歴の位置に戻れる" do
    latest
    options = { q: "3番", category_id: category.id, sort: "title" }
    get team_records_path(team), params: options
    expect(titles).to eq([ second.title ])
    expect(links.map(&:text).map(&:strip)).to eq([ latest.title, first.title ])
    expect(html.at_css(".consultation-thread summary").text).to include("ほかの相談を見る（2件）")
    expect(html.at_css("#record_#{latest.id} a")["href"]).to eq(team_record_path(team, latest, options))
    get links.first["href"]
    back = team_records_path(team, **options, anchor: "record_#{latest.id}")
    expect(html.at_css("a.records-back")["href"]).to eq(back)
    get team_records_path(team), params: { q: "交換窓口" }
    expect(titles).to eq([ first.title ])
    expect(html.at_css(".consultation-thread-count").text).to include("相談中 2件・完結 1件")
  end

  it "別にした引用は独立したカードで、続きはそのカードだけにまとまる" do
    separate = publish("別の相談", source: first, group_with_source: false)
    get team_records_path(team)
    expect(titles).to eq([ separate.title, first.title ])
    expect(html.at_css(".record-citation-link")["href"]).to eq(team_record_path(team, first))
    follow_up = publish("別の相談の続き", source: separate)
    get team_records_path(team)
    expect(titles).to eq([ follow_up.title, first.title ])
    expect(links.map(&:text).map(&:strip)).to eq([ separate.title ])
  end

  it "取り下げた起点の内容は含めず、後続の相談が残る限りはまとめる" do
    latest
    old_title = first.title
    first.withdraw_consultation!(colleague, confirmation: first.withdrawal_confirmation(colleague))
    get team_records_path(team)
    expect(titles).to eq([ latest.title ])
    expect(links.map(&:text).map(&:strip)).to eq([ second.title ])
    expect(html.text).not_to include(old_title, "取り下げ済み")
    second.withdraw_consultation!(member, confirmation: second.withdrawal_confirmation(member))
    get team_records_path(team)
    expect(titles).to eq([ latest.title ])
    expect(html.at_css(".consultation-thread, .record-citation-label, .record-citation-link")).to be_nil
  end

  it "本人限定の解決はカードも履歴も件数だけ表示し、他チームの記録も混ぜない" do
    draft = { "category_id" => category.id, "body" => "本人限定の解決メモ" }
    ConsultationResolution.resolve!(colleague, first.id, SecureRandom.uuid, draft)
    get team_records_path(team)
    expect(html.at_css(".record-card > .resolution-count").text).to include("1件")
    expect(html.text).not_to include(draft["body"])
    latest
    foreign = publish("別店舗の相談", author: join(Team.create!(name: "別店舗")))
    foreign.update!(consultation_thread_id: first.id)
    get team_records_path(team)
    expect(html.at_css(".consultation-thread .resolution-count").text).to include("1件")
    expect(html.text).not_to include(draft["body"], foreign.title)
    expect(html.at_css(".consultation-thread-count").text).to include("同じ件の相談 3件")
  end

  it "履歴が増えても一覧のSELECT件数が増えない" do
    second
    get team_records_path(team)
    initial = query_count
    5.times { |i| publish("追加の相談#{i}", source: second) }
    expect(query_count).to be <= initial
    expect(links.size).to eq(6)
  end

  it "体験用のリングを引用しても、案内中の検索で元の説明を開けて、種類を選べば相談中の投稿が出る" do
    category
    other
    delete session_path
    user = create(:user, email_verified_at: Time.current)
    trial = PersonalTrial.start!(user)
    post session_path, params: { email: user.email, password: user.password }
    ring = trial.trial_sample("rings")
    follow_up = publish("リングについて", author: trial.memberships.find_by!(user: user), source: ring)
    get team_records_path(trial, q: "リング")
    expect(html.at_css("#record_#{ring.id} .guided-trial-example")).to be_present
    expect(links.map(&:text).map(&:strip)).to eq([ follow_up.title ])
    get team_records_path(trial, q: "リング", kind: "open")
    expect(titles).to eq([ follow_up.title ])
    expect(links.first["href"]).to eq(team_record_path(trial, ring, q: "リング", kind: "open"))
  end

  def publish(title, author: member, source: nil, cat: category, **options)
    ConsultationForm.new(category_id: cat.id, title: title, body: "前の点検先でいいですか？",
                         quoted_record_id: source&.id, group_with_source: source.present?,
                         submission_key: SecureRandom.uuid, **options).save!(author)
  end

  def join(studio)
    studio.memberships.create!(user: create(:user, email_verified_at: Time.current), role: "member",
                               joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end

  def html
    Nokogiri::HTML(response.body)
  end

  def titles
    html.css(".record-card h2").map { |heading| heading.text.strip }
  end

  def links
    html.css(".consultation-thread a")
  end

  def query_count
    count = 0
    capture = lambda do |event|
      count += 1 if event.payload[:name] != "SCHEMA" && event.payload[:sql].lstrip.start_with?("SELECT")
    end
    ActiveSupport::Notifications.subscribed(capture, "sql.active_record") { get team_records_path(team) }
    count
  end
end
