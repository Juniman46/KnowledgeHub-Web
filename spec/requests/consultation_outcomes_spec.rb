require "rails_helper"

RSpec.describe "相談を対応結果で完結する", type: :request do
  let(:team) { Team.create!(name: "時計係") }
  let(:password) { "consultation-test-password" }
  let(:owner) { add_member(team, "相談担当") }
  let(:colleague) { add_member(team, "同僚") }
  let(:original_body) { "貸し出し用の時計が止まりました。" }
  let(:result_body) { "電池を交換したら動きました。" }
  let!(:record) do
    category = Category.find_or_create_by!(name: "設備・備品")
    ConsultationForm.new(title: "時計の故障", body: original_body, category_id: category.id,
                         submission_key: SecureRandom.uuid).save!(owner)
  end
  let(:details_path) { team_record_path(team, record, sort: "title") }
  let(:new_path) { new_team_record_outcome_path(team, record, sort: "title") }
  let(:submit_path) { team_record_outcome_path(team, record, sort: "title") }

  context "相談者が結果を記録するとき" do
    before { log_in(owner) }

    it "返信が0件でも詳細から結果を確定でき、元の相談に戻る" do
      get details_path
      link = html.css("a").find { |item| item.text.strip == "対応結果を記録する" }
      expect(link["href"]).to eq(new_path)
      get link["href"]
      form = html.at_css("form[action='#{submit_path}']")
      field_id = form.at_css("textarea[name='outcome[body]']")["id"]
      expect(form.at_css("label[for='#{field_id}']").text.strip).to eq("対応結果")
      post form["action"], params: { outcome: { body: result_body } }
      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(details_path)

      outcome = record.reload.outcome_entry
      expect(record).to be_completed
      expect(outcome).to have_attributes(author_membership: owner, author_name: owner.user.display_name)
      expect(outcome.entry_versions.sole).to have_attributes(version_no: 1, body: result_body, editor_membership: owner)
      follow_redirect!
      expect(response.body).to include(original_body, result_body, "まだ返信はありません。")
      expect(response.body).not_to include(new_path)
      get new_path
      expect(response).to have_http_status(:not_found)
    end

    it "完結日と最終更新日が異なるときも一覧に結果と完結時の記録者・日時を表示する" do
      submit
      outcome = record.reload.outcome_entry
      outcome.update!(published_at: Time.utc(2026, 12, 10, 16))
      record.touch(time: outcome.published_at + 2.days)
      get team_records_path(team, sort: "title")
      card = html.at_css(".record-card")
      expect(card.text).to include("完結済み", result_body, owner.user.display_name)
      expect(card.at_css(".record-entry-meta time").text).to eq("2026-12-11 01:00")
      expect(card.at_css(".record-updated time").text).to eq("2026-12-13 01:00")
    end

    it "日本時間の午前2時台の完結を分単位で表示し、日時属性には秒も残す" do
      submit
      completed_at = Time.utc(2026, 12, 9, 17, 29, 47)
      record.reload.outcome_entry.update!(published_at: completed_at)
      record.touch(time: completed_at)

      get team_records_path(team)
      card = html.at_css(".record-card")
      [ ".record-entry-meta time", ".record-updated time" ].each do |selector|
        time = card.at_css(selector)
        expect(time.text).to eq("2026-12-10 02:29")
        expect(Time.iso8601(time["datetime"])).to eq(completed_at)
      end
    end

    it "チームの仲間が完結後も原文・返信・共有済み経過を読み返せて、個人の下書きは表示されない" do
      RecordEntry.publish!(record: record, membership: colleague, kind: "reply", body: "予備の電池があります。")
      RecordEntry.publish!(record: record, membership: owner, kind: "progress", body: "受付から電池を借りました。")
      Draft.progress_for(record, owner).update!(body: "念のため自分で確認中")
      submit
      delete session_path
      log_in(colleague)
      get details_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(original_body, "予備の電池があります。", colleague.user.display_name,
                                       "受付から電池を借りました。", result_body, owner.user.display_name)
      expect(response.body).not_to include("念のため自分で確認中", new_path)
    end

    it "同じ結果の再送は1件に収まり、別の本文が届いても確定済みの結果は上書きされない" do
      expect { 2.times { submit } }.to change(RecordEntry, :count).by(1).and change(EntryVersion, :count).by(1)
      expect(response).to redirect_to(details_path)
      submit("別の画面で入力した対応結果")
      expect(response).to have_http_status(:conflict)
      outcome = record.record_entries.where(kind: "outcome").sole
      expect(outcome.entry_versions.sole.body).to eq(result_body)
    end

    it "完結フォームで選んだ追加カテゴリを、再送しても主カテゴリと別に一度だけ保存する" do
      primary = record.primary_category
      extra = Category.find_or_create_by!(name: "お客様対応")
      get new_path
      checkbox = html.at_css("input[type='checkbox'][name='outcome[additional_category_ids][]'][value='#{extra.id}']")
      expect(checkbox).to be_present
      input = { body: result_body, additional_category_ids: [ primary.id, checkbox["value"], checkbox["value"] ] }
      expect { 2.times { post submit_path, params: { outcome: input } } }
        .to change(RecordCategory, :count).by(1).and change(RecordEntry, :count).by(1)
      expect(response).to redirect_to(details_path)
      expect(record.reload.primary_category).to eq(primary)
      expect(record.categories).to contain_exactly(primary, extra)
      get team_records_path(team, category_id: extra.id)
      expect(html.css(".record-card").map { |card| card.at_css("h2").text }).to eq([ record.title ])
      expect(html.at_css(".record-card").text).to include(result_body)

      post submit_path, params: { outcome: { body: result_body, additional_category_ids: [] } }
      expect(response).to have_http_status(:conflict)
      expect(record.reload.categories).to contain_exactly(primary, extra)
    end

    it "選べない追加カテゴリを受け取ったときは対応結果とカテゴリの一部だけを保存しない" do
      primary = record.primary_category
      extra = Category.find_or_create_by!(name: "お客様対応")
      input = { body: result_body, additional_category_ids: [ extra.id, "-1" ] }
      post submit_path, params: { outcome: input }
      expect(response).to have_http_status(:unprocessable_content)
      expect(html.at_css("textarea").text.delete_prefix("\n")).to eq(result_body)
      expect(record.reload).to have_attributes(status: "open", outcome_entry: nil)
      expect(record.categories).to contain_exactly(primary)
    end

    it "過去の未確定の結果を初版に残し、本人が確定した本文だけをチームに表示する" do
      entry = RecordEntry.publish!(record: record, membership: owner, kind: "outcome", body: "途中の文")
      submit
      expect(response).to redirect_to(details_path)
      submit
      expect(response).to redirect_to(details_path)

      expect(record.reload).to be_completed
      expect(record.record_entries.where(kind: "outcome").sole).to eq(entry)
      versions = entry.entry_versions.order(:version_no).pluck(:version_no, :body)
      expect(versions).to eq([ [ 1, "途中の文" ], [ 2, result_body ] ])
      delete session_path
      log_in(colleague)
      get details_path
      expect(response.body).to include(result_body)
      expect(response.body).not_to include("途中の文")
    end

    it "本文が空白ならエラーを表示し、相談中のまま入力をやり直せる" do
      submit("   \n  ")
      expect(response).to have_http_status(:unprocessable_content)
      expect(html.at_css("[role='alert']").text.strip).to be_present
      expect(html.at_css("textarea[name='outcome[body]']")).to be_present
      expect(record.reload.status).to eq("open")
      expect(record.outcome_entry).to be_nil
    end

    it "直接共有の記録は相談完結の対象にならない" do
      record.update!(origin: "direct_share")
      expect_denied(team)
    end

    it "退会後は相談者自身でも完結させられない" do
      owner.update!(left_at: Time.current)
      expect_denied(team)
    end

    it "初回の歓迎画面を確認するまでは完結画面と投稿が歓迎画面へ戻る" do
      owner.update!(welcome_seen_at: nil)
      get new_path
      expect(response).to redirect_to(team_welcome_path(team))
      submit
      expect(response).to redirect_to(team_welcome_path(team))
      expect(record.reload.outcome_entry).to be_nil
    end
  end

  it "同じチームの代表者でも、他人の相談の完結フォームを開いたり確定したりできない" do
    colleague.update!(role: "representative")
    log_in(colleague)
    get details_path
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include(new_path)
    expect_denied(team)
  end

  it "別チームの利用者は、所属チーム・対象チームのどちらのURLでも完結できない" do
    other_team = Team.create!(name: "別チーム")
    log_in(add_member(other_team, "別チームのスタッフ"))
    expect_denied(other_team)
    expect_denied(team)
  end

  it "未ログインでは入力画面も確定操作もログイン画面に戻る" do
    get new_path
    expect(response).to redirect_to(new_session_path)
    submit
    expect(response).to redirect_to(new_session_path)
    expect(record.reload.outcome_entry).to be_nil
  end

  def expect_denied(group)
    get new_team_record_outcome_path(group, record)
    expect(response).to have_http_status(:not_found)
    post team_record_outcome_path(group, record), params: { outcome: { body: result_body } }
    expect_denied_without_change
  end

  def expect_denied_without_change
    expect(response).to have_http_status(:not_found)
    expect(record.reload).to have_attributes(status: "open", outcome_entry: nil)
  end

  def submit(body = result_body)
    get new_path
    marker = html.at_css("input[name='outcome[reply_review]']")&.[]("value")
    post submit_path, params: { outcome: { body: body, reply_review: marker } }
  end

  def log_in(member)
    post session_path, params: { email: member.user.email, password: password }
    expect(response).to redirect_to(account_path)
  end

  def add_member(group, name)
    user = create(:user, display_name: name, password: password, email_verified_at: Time.current)
    group.memberships.create!(role: "member", user: user, joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end

  def html
    Nokogiri::HTML(response.body)
  end
end
