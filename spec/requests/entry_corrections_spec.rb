require "rails_helper"

RSpec.describe "投稿の訂正と履歴", type: :request do
  let(:team) { Team.create!(name: "窓口係") }
  let(:author) { member(team, "投稿時の署名") }
  let(:reader) { member(team, "仲間") }
  let(:record) do
    team.records.create!(opened_by_membership: author, title: "備品の記録", origin: "consultation", status: "completed")
  end
  let(:options) { { q: "受付", sort: "title" } }
  let(:detail) { team_record_path(team, record, options) }

  before { log_in(author) }

  %w[original reply outcome addendum].each do |kind|
    it "#{kind}は本人が既存の本文を訂正でき、再送しても同じ版が増えない" do
      entry = publish(kind, "交換は未実施です。")
      get detail
      edit_link = edit_team_record_entry_correction_path(team, record, entry, options)
      expect(html.css("a").map { |node| node["href"] }).to include(edit_link)
      get edit_link
      expect(html.at_css("textarea").text.strip).to eq("交換は未実施です。")
      author.user.update!(display_name: "訂正時の署名")
      expect { 2.times { correct(entry, "受付番号が分かりました。") } }.to change(EntryVersion, :count).by(1)
      expect(response).to redirect_to(detail)
      follow_redirect!
      expect(response.body).to include("受付番号が分かりました。", "訂正履歴を見る")
      get path(entry)
      expect(html.css("section").map(&:text).first).to include("投稿時の署名", "交換は未実施です。")
      expect(html.css("section").map(&:text).last).to include("訂正時の署名", "受付番号が分かりました。")
      expect(html.css("section time").last["datetime"]).to be_present
    end
  end

  it "直接共有では共有時の本文とコメント投稿時の本文を各訂正履歴で確認できる" do
    record.update!(origin: "direct_share")
    shared = publish("outcome", "練習会は木曜日です。")
    comment = publish("addendum", "参加します。")
    get edit_team_record_entry_correction_path(team, record, comment)
    expect(html.at_css("h1").text).to eq("コメントを訂正する")
    correct(shared, "練習会は金曜日です。")
    get path(shared)
    expect(html.at_css("section h2").text).to eq("共有時の本文")
    correct(comment, "途中から参加します。")
    get path(comment)
    expect(html.at_css("section h2").text).to eq("投稿時の本文")
  end

  it "共有コメントの訂正と履歴から、絞り込みを保持して同じコメントへ戻る" do
    record.update!(origin: "direct_share")
    publish("outcome", "練習会のお知らせ")
    comment = publish("addendum", "一行目\n二行目")
    anchor = "comment_record_entry_#{comment.id}"
    back = team_record_path(team, record, options.merge(anchor: anchor))

    get edit_team_record_entry_correction_path(team, record, comment, options)
    expect(html.at_css(".records-back")).to have_attributes(text: "保存せずに戻る")
    expect(html.at_css(".records-back")["href"]).to eq(back)
    correct(comment, "一行目\n二行目\n三行目")
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(back)
    follow_redirect!
    expect(html.at_css("##{anchor} [data-record-comment-notice]").text).to eq("訂正を保存しました。")
    expect(html.at_css("##{anchor} .consultation-body").text).to eq("一行目\n二行目\n三行目")
    get detail
    expect(html.at_css("[data-record-comment-notice]")).to be_nil
    get path(comment)
    expect(html.at_css(".records-back")["href"]).to eq(back)
    expect(html.at_css("[data-record-comment-notice]")).to be_nil
  end

  it "一覧の訂正済みコメントから履歴を読み、同じ絞り込みとコメントへ戻る" do
    record.update!(origin: "direct_share")
    publish("outcome", "受付で開催します。")
    comment = publish("addendum", "参加します。")
    other = publish("addendum", "後から向かいます。")
    correct(comment, "途中から参加します。")
    delete session_path
    log_in(reader)

    get team_records_path(team, options)
    id = "comment_record_entry_#{comment.id}"
    other_id = "comment_record_entry_#{other.id}"
    link = html.at_css("##{id} .record-correction-badge")
    expect(link.text).to eq("訂正済み")
    expect(html.at_css("##{other_id} .record-correction-badge")).to be_nil
    get link["href"]
    expect(html.at_css("h1").text).to eq("訂正履歴")
    back = team_records_path(team, options.merge(open_comment: comment.id, anchor: id))
    expect(html.at_css(".records-back")["href"]).to eq(back)
    get back
    expect(html.at_css("details[open] ##{id} .record-addendum-body").text.strip).to eq("途中から参加します。")
    expect(html.at_css("details[open] ##{id} time")["datetime"]).to eq(comment.published_at.iso8601)
  end

  it "完結前の未公開版を公開せず、本人が確定した版・署名と訂正後の版を読み分けられる" do
    record.update!(status: "open")
    entry = publish("outcome", "共有前の下書き")
    confirmed = "購入店の窓口が判明。"
    record.complete_consultation!(membership: author, body: confirmed)
    correct(entry, "購入店の担当窓口が判明。", base: 2)
    expect(record.reload.complete_consultation!(membership: author, body: confirmed)).to eq(:already_completed)
    delete session_path
    log_in(reader)
    get path(entry)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(confirmed, "投稿時の署名", "第2版", "第3版", "対応結果を確定した時の本文")
    expect(response.body).not_to include("共有前の下書き")
  end

  it "他メンバーは履歴を読めるが、編集画面・直接の更新は拒否される" do
    entry = publish("outcome", "元の文")
    correct(entry, "本人の訂正")
    delete session_path
    log_in(reader)
    get path(entry)
    expect(response.body).to include("本人の訂正")
    denied_edit(entry)
    get detail
    expect(response.body).not_to include("この投稿を訂正する")
  end

  it "別チーム・別の記録・公開前の結果や共有メモは訂正履歴から取得できない" do
    entry = publish("outcome", "非公開の結果")
    foreign = Team.create!(name: "別チーム")
    another = team.records.create!(opened_by_membership: author, title: "別の相談", origin: "consultation", status: "open")
    get team_record_entry_correction_path(foreign, record, entry)
    expect(response).to have_http_status(:not_found)
    get team_record_entry_correction_path(team, another, entry)
    expect(response).to have_http_status(:not_found)
    record.update!(status: "open")
    [ entry, publish("progress", "対応経過") ].each do |hidden|
      get path(hidden)
      expect(response).to have_http_status(:not_found)
      denied_edit(hidden)
    end
  end

  it "他画面の訂正後は古い入力を維持し、最新の本文を読み直した上で新しい版に保存する" do
    entry = publish("reply", "元の返信")
    correct(entry, "早い訂正")
    expect { correct(entry, "後の画面からの訂正") }.not_to change(EntryVersion, :count)
    expect(response).to have_http_status(:conflict)
    expect(html.at_css("textarea").text.strip).to eq("後の画面からの訂正")
    expect(response.body).to include("早い訂正")
    correct(entry, "後の画面からの訂正", base: 2)
    expect(response).to redirect_to(detail)
    expect(entry.entry_versions.order(:version_no).pluck(:body)).to eq(%w[元の返信 早い訂正 後の画面からの訂正])
    expect { correct(entry, "  ", base: 3) }.not_to change(EntryVersion, :count)
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "完結した相談文を訂正すると最新の語句で一覧から探せる" do
    entry = publish("original", "購入前の連絡先")
    correct(entry, "購入後の受付先")
    get team_records_path(team), params: { q: "購入後の受付先" }
    expect(html.css(".record-card h2").map(&:text)).to eq([ record.title ])
    get team_records_path(team), params: { q: "購入前の連絡先" }
    expect(html.css(".record-card")).to be_empty
  end

  def member(group, name)
    user = create(:user, display_name: name, email_verified_at: Time.current)
    group.memberships.create!(role: "member", user: user, joined_at: 1.week.ago, welcome_seen_at: Time.current)
  end

  def log_in(person)
    post session_path, params: { email: person.user.email, password: person.user.password }
    expect(response).to redirect_to(account_path)
  end

  def publish(kind, body)
    RecordEntry.publish!(record: record, membership: author, kind: kind, body: body)
  end

  def path(entry)
    team_record_entry_correction_path(team, record, entry, options)
  end

  def correct(entry, body, base: 1)
    patch path(entry), params: { correction: { body: body, base_version: base } }
  end

  def denied_edit(entry)
    get edit_team_record_entry_correction_path(team, record, entry)
    expect(response).to have_http_status(:not_found)
    expect { correct(entry, "ほかの内容", base: 2) }.not_to change(EntryVersion, :count)
    expect(response).to have_http_status(:not_found)
  end

  def html
    Nokogiri::HTML(response.body)
  end
end
