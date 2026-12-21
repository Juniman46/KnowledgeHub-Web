require "rails_helper"

RSpec.describe "完結した記録への追記", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:team) { Team.create!(name: "部品窓口チーム") }
  let(:owner) { create(:user, display_name: "元の担当者", email_verified_at: Time.current) }
  let(:newcomer) { create(:user, display_name: "後から参加した担当者", email_verified_at: Time.current) }
  let(:opener) { join(team, owner, 10.days.ago) }
  let(:origin) { "consultation" }
  let(:outcome_body) { "購入店に問い合わせて、交換窓口が分かりました。" }
  let(:addendum_body) { "その窓口に型番を伝えたら、交換部品が届きました。" }
  let!(:record) do
    team.records.create!(opened_by_membership: opener, title: "備品の交換窓口", origin: origin,
                         status: "completed", created_at: 5.days.ago)
  end
  let!(:outcome) do
    entry = record.record_entries.create!(author_membership: opener, author_name: owner.display_name,
                                          kind: "outcome", published_at: 4.days.ago)
    entry.entry_versions.create!(version_no: 1, body: outcome_body, editor_membership: opener)
    entry
  end
  let!(:member) { join(team, newcomer, 1.day.ago) }

  around { |example| travel_to(Time.utc(2026, 12, 9, 17, 29, 47)) { example.run } }
  before { sign_in(newcomer) }

  it "後から入ったメンバーが表題順の一覧から過去の記録を開き、自分の経験だけを追記する" do
    get team_records_path(team, sort: "title")
    get html.at_css(".record-card h2 a")["href"]
    form = addendum_form
    expect(form.ancestors("details").first.at_css("summary").text.strip).to eq("自分の経験を追記する")
    expect(form.at_css("label").text.strip).to eq("追記の本文")
    expect(form.at_css("input[type='submit']")["value"]).to eq("追記を保存する")
    expect(form["action"]).to eq(team_record_addenda_path(team, record, sort: "title"))
    expect(outcome.published_at).to be < member.joined_at
    expect(section("仲間の追記")).to be_nil

    expect { submit_form(form) }.to change(RecordEntry, :count).by(1).and change(EntryVersion, :count).by(1)
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(team_record_path(team, record, sort: "title"))
    follow_redirect!
    expect(section("仲間の追記").text).to include(newcomer.display_name, addendum_body)
    expect(section("仲間の追記").text).not_to include(outcome_body)
    expect(section("対応結果").text).to include(owner.display_name, outcome_body)
    expect(section("対応結果").text).not_to include(addendum_body)
  end

  it "元の確定結果の本文・記録者・時刻を保ち、追記には新しい記録者と日本時間の日時を表示する" do
    published_at = outcome.published_at
    submit
    added = record.addenda.sole
    expect(added).to have_attributes(author_membership: member, author_name: newcomer.display_name)
    expect(added.entry_versions.sole).to have_attributes(version_no: 1, body: addendum_body, editor_membership: member)
    expect(record.reload).to have_attributes(outcome_entry: outcome, status: "completed")
    expect(outcome.reload).to have_attributes(author_membership: opener, author_name: owner.display_name,
                                              published_at: published_at)
    expect(outcome.entry_versions.sole).to have_attributes(version_no: 1, body: outcome_body, editor_membership: opener)

    delete session_path
    sign_in(owner)
    get team_record_path(team, record)
    timestamp = "2026-12-10 02:29"
    expect(section("仲間の追記").at_css("time").text.strip).to eq(timestamp)
    get team_records_path(team)
    entry = html.at_css(".record-card .record-addendum")
    expect(entry.text).to include(addendum_body, newcomer.display_name)
    expect(entry.at_css("time").text.strip).to eq(timestamp)
  end

  context "相談を経ずに共有した記録" do
    let(:origin) { "direct_share" }

    it "共有内容と区別してコメントを投稿でき、一覧ではコメントを開閉できる" do
      get team_record_path(team, record)
      form = addendum_form
      summary = form.ancestors("details").first.at_css("summary")
      expect(summary.at_css(".record-comment-open").text).to eq("コメントする")
      expect(summary.at_css(".record-comment-close").text).to eq("コメント欄を閉じる")
      expect(form.at_css("label").text.strip).to eq("コメントの本文")
      expect(form.at_css("input[type='submit']")["value"]).to eq("コメントを投稿する")
      submit_form(form)
      entry = record.record_entries.where(kind: "addendum").sole
      id = "comment_record_entry_#{entry.id}"
      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(team_record_path(team, record, anchor: id))
      follow_redirect!
      expect(html.at_css("##{id} [role='status']").text).to eq("コメントを投稿しました。")
      expect(html.css("[data-record-comment-notice]").size).to eq(1)
      expect(section("共有内容").text).to include(outcome_body)
      expect(section("仲間のコメント").text).to include(addendum_body, "このコメントを訂正する")
      expect(section("仲間の返信")).to be_nil
      get team_record_path(team, record)
      expect(html.at_css("[data-record-comment-notice]")).to be_nil
      get team_records_path(team)
      expect(html.at_css(".record-addenda summary").text).to include("コメント1件を見る", "コメント1件を閉じる")
    end

    it "同じ日の共有時刻と、その後のコメントによる更新時刻を区別する" do
      outcome.update!(published_at: 2.hours.ago)
      submit
      get team_records_path(team)
      card = html.at_css(".record-card")
      expect(card.at_css(".record-entry-meta time").text).to eq("2026-12-10 00:29")
      expect(card.at_css(".record-card-meta .record-updated time").text).to eq("2026-12-10 02:29")
      expect(card.at_css(".record-addendum time").text).to eq("2026-12-10 02:29")

      get team_record_path(team, record)
      expect(section("共有内容").at_css("time").text).to eq("2026-12-10 00:29")
      expect(section("仲間のコメント").at_css("time").text).to eq("2026-12-10 02:29")
    end

    it "空白のコメントは保存せず、コメント欄で再入力を促す" do
      expect { submit(body: " ") }.not_to change(RecordEntry, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(addendum_form.at_css("[role='alert']").text).to eq("コメントの本文を入力してください。")
    end
  end

  it "同時刻でも共有のコメントは古い順、相談の追記は新しい順に一覧と詳細で表示する" do
    share = team.records.create!(opened_by_membership: opener, origin: "direct_share",
                                 title: "練習会", status: "completed")
    RecordEntry.publish!(record: share, membership: opener, kind: "outcome", body: "参加者募集")
    [ record, share ].each do |target|
      %w[先発 後発].each do |text|
        RecordEntry.publish!(record: target, membership: member, kind: "addendum", body: text)
      end
    end
    get team_records_path(team)
    list = html
    { record => %w[後発 先発], share => %w[先発 後発] }.each do |target, order|
      expect(list.css("#record_#{target.id} .record-addendum-body").map(&:text)).to eq(order)
      get team_record_path(team, target)
      expect(html.css(".record-replies .consultation-body").map(&:text)).to eq(order)
    end
  end

  it "同じフォームを再送しても1件のままで、新しく開いたフォームからは別の経験を追記できる" do
    get team_record_path(team, record)
    form = addendum_form
    expect { 2.times { submit_form(form) } }
      .to change(RecordEntry, :count).by(1).and change(EntryVersion, :count).by(1)
    expect(response).to redirect_to(team_record_path(team, record))
    follow_redirect!
    expect { submit_form(addendum_form, "翌月も同じ窓口で手配できました。") }.to change(RecordEntry, :count).by(1)
  end

  it "保存後に同じ受付番号で別の本文が届いたら、先の追記を保ち、新しい番号で再入力できる" do
    get team_record_path(team, record)
    form = addendum_form
    submit_form(form)
    revised_body = "同じ窓口で別の型番の部品も手配できました。"
    expect { submit_form(form, revised_body) }.not_to change(RecordEntry, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect(record.addenda.sole.entry_versions.sole.body).to eq(addendum_body)
    expect(addendum_form.at_css("textarea").text.strip).to eq(revised_body)
    fresh_key = submission_key(addendum_form)
    expect(fresh_key).to be_present
    expect(fresh_key).not_to eq(submission_key(form))
  end

  it "本文が空白なら保存せず、元の結果と追記フォームを表示する" do
    expect { submit(body: " \n ") }.not_to change(RecordEntry, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect(html.at_css("[role='alert']").text.strip).to be_present
    expect(section("対応結果").text).to include(outcome_body)
    expect(addendum_form).to be_present
  end

  it "受付番号が壊れている場合、入力本文と新しい番号でやり直せる" do
    expect { submit(key: "invalid") }.not_to change(RecordEntry, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect(addendum_form.at_css("textarea").text.strip).to eq(addendum_body)
    expect(submission_key(addendum_form)).to be_present
    expect(submission_key(addendum_form)).not_to eq("invalid")
  end

  it "相談中の記録には追記欄を表示せず、直接投稿も受け付けない" do
    record.update!(status: "open")
    get team_record_path(team, record)
    expect(addendum_form).to be_nil
    expect { submit }.not_to change(RecordEntry, :count)
    expect(response).to have_http_status(:not_found)
  end

  it "退会後や別チームのURLでは以前の記録に追記できない" do
    other_team = Team.create!(name: "別のチーム")
    join(other_team, newcomer, 1.day.ago)
    member.update!(left_at: Time.current)
    [ team, other_team ].each do |group|
      expect { submit(group: group) }.not_to change(RecordEntry, :count)
      expect(response).to have_http_status(:not_found)
      expect(response.body).not_to include(outcome_body)
    end
  end

  it "初回案内を終えるまでは歓迎画面へ戻り、未ログインならログイン画面へ戻る" do
    member.update!(welcome_seen_at: nil)
    expect { submit }.not_to change(RecordEntry, :count)
    expect(response).to redirect_to(team_welcome_path(team))
    delete session_path
    expect { submit }.not_to change(RecordEntry, :count)
    expect(response).to redirect_to(new_session_path)
  end

  def join(group, user, joined_at)
    group.memberships.create!(user: user, role: "member", joined_at: joined_at, welcome_seen_at: joined_at)
  end

  def sign_in(user)
    post session_path, params: { email: user.email, password: user.password }
    expect(response).to redirect_to(account_path)
  end

  def html
    Nokogiri::HTML(response.body)
  end

  def section(heading)
    html.css("section").find { |item| item.at_css("h2")&.text&.strip == heading }
  end

  def addendum_form
    html.css("form").find { |form| form.at_css("textarea[name='addendum[body]']") }
  end

  def submission_key(form)
    form.at_css("input[name='addendum[submission_key]']")["value"]
  end

  def submit_form(form, body = addendum_body)
    post form["action"], params: { addendum: { body: body, submission_key: submission_key(form) } }
  end

  def submit(group: team, body: addendum_body, key: SecureRandom.uuid)
    post team_record_addenda_path(group, record), params: { addendum: { body: body, submission_key: key } }
  end
end
