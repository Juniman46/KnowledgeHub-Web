require "rails_helper"

RSpec.describe "チームの記録詳細", type: :request do
  let(:team) { Team.create!(name: "青空スタジオ") }
  let(:other_team) { Team.create!(name: "夕凪スタジオ") }
  let(:opener) { join(team, create(:user, display_name: "テスト担当")) }
  let(:reader) { create(:user, display_name: "テスト同僚", email_verified_at: Time.current) }
  let(:record) do
    team.records.create!(title: "貸出用時計の相談", opened_by_membership: opener, origin: "consultation", status: "open")
  end
  let(:published_at) { Time.zone.local(2026, 12, 2, 9) }
  let(:original_body) { "貸出用の時計が止まりました。" }

  before { add_entry("original", original_body, "編集後の相談文です。") }

  context "同じチームの別メンバーが読むとき" do
    let!(:colleague) { join(team, reader) }

    before { sign_in }

    { "更新順" => nil, "表題順" => "title" }.each do |label, sort|
      it "#{label}の一覧で表題を開き、詳細から同じ並び順に戻れる" do
        get team_records_path(team, sort: sort)
        get link_to_text(record.title)["href"]
        expect(response).to have_http_status(:ok)
        expect(html.at_css("h1").text.strip).to eq(record.title)
        expect(response.headers.fetch("Cache-Control")).to include("no-store")

        get link_to_text("チームの記録に戻る")["href"]
        expect(response).to have_http_status(:ok)
        expect(html.at_css(".records-sort [aria-current='true']").text.strip).to eq(label)
        expect(link_to_text(record.title)).to be_present
      end
    end

    it "最初の返信を待つ相談でも原文を読み、返信がまだないことを確認できる" do
      get team_record_path(team, record)

      expect(section("相談の原文").text).to include(original_body)
      expect(section("仲間の返信").text).to include("まだ返信はありません。")
    end

    it "相談は投稿時の原文を残し、仲間の返信は最新の本文を投稿日時・ID順で表示する" do
      add_entry("reply", "先に登録された翌日の助言", author: colleague, at: published_at + 1.day)
      add_entry("reply", "修正前の助言", "最初の助言", author: colleague)
      add_entry("reply", "同時刻の二つ目の助言", author: colleague)
      add_entry("outcome", "未完結の対応結果")

      get team_record_path(team, record)

      expect(section("相談の原文").text).to include(original_body, opener.user.display_name)
      replies = section("仲間の返信").text
      expect(replies).to include(colleague.user.display_name)
      expect(replies).to match(/最初の助言.*同時刻の二つ目の助言.*先に登録された翌日の助言/m)
      expect(html.css("h2").map(&:text)).not_to include("対応結果")
      expect(response.body).not_to include("編集後の相談文です。", "修正前の助言", "未完結の対応結果")
    end

    it "完結した相談では返信と対応結果を読み分け、結果の投稿日と投稿者名を確認できる" do
      record.update!(status: "completed")
      add_entry("reply", "電池を確認してみてください。", author: colleague)
      outcome = add_entry("outcome", "動作確認の途中です。", "電池を交換し、時計が動きました。", at: Time.utc(2026, 12, 3, 16))

      get team_record_path(team, record)

      expect(section("相談の原文").text).to include(original_body)
      expect(section("仲間の返信").text).to include("電池を確認してみてください。")
      result = section("対応結果")
      expect(result.text).to include("電池を交換し、時計が動きました。", opener.user.display_name)
      expect(result.at_css("time").text.strip).to eq(I18n.l(outcome.published_at.in_time_zone("Tokyo").to_date))
      expect(result.text).not_to include("電池を確認してみてください。", "動作確認の途中です。")
    end

    it "相談を経ずに共有した対応結果は一度だけ表示する" do
      record.update!(origin: "direct_share", status: "completed")
      add_entry("outcome", original_body)

      get team_record_path(team, record)

      expect(section("対応結果").text).to include(original_body)
      expect(html.at_css("main").text.scan(original_body).size).to eq(1)
      expect(html.css("h2").map(&:text)).not_to include("相談の原文", "仲間の返信")
      expect(response.body).not_to include("編集後の相談文です。")
    end
  end

  it "未ログインの閲覧者はログイン画面へ戻る" do
    get team_record_path(team, record)

    expect(response).to redirect_to(new_session_path)
    expect(response.body).not_to include(record.title, original_body)
  end

  it "どのチームにも所属していない利用者には詳細を返さない" do
    sign_in
    expect_hidden(team)
  end

  it "別チームの現役メンバーには、対象チームのURLでも自分のチームのURLでも詳細を返さない" do
    join(other_team, reader)
    sign_in
    expect_hidden(team)
    expect_hidden(other_team)
  end

  it "退会済みメンバーには詳細を返さない" do
    join(team, reader).update!(left_at: Time.current)
    sign_in
    expect_hidden(team)
  end

  def join(group, user)
    group.memberships.create!(user: user, role: "member", joined_at: 1.week.ago, welcome_seen_at: Time.current)
  end

  def add_entry(kind, *bodies, author: opener, at: published_at)
    entry = record.record_entries.create!(kind: kind, author_membership: author,
                                          author_name: author.user.display_name, published_at: at)
    bodies.each_with_index do |body, index|
      entry.entry_versions.create!(version_no: index + 1, body: body, editor_membership: author)
    end
    entry
  end

  def sign_in
    post session_path, params: { email: reader.email, password: reader.password }
    expect(response).to redirect_to(account_path)
  end

  def expect_hidden(group)
    get team_record_path(group, record)
    expect(response).to have_http_status(:not_found)
    expect(response.body).not_to include(record.title, original_body)
  end

  def html
    Nokogiri::HTML(response.body)
  end

  def link_to_text(text)
    html.css("a").find { |link| link.text.strip == text }
  end

  def section(heading)
    html.css("section").find { |element| element.at_css("h2")&.text&.strip == heading }
  end
end
