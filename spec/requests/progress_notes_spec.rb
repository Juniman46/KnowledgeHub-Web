require "rails_helper"

RSpec.describe "相談の対応メモ", type: :request do
  let(:team) { Team.create!(name: "備品担当チーム") }
  let(:owner) { add_member(team, "相談者") }
  let(:colleague) { add_member(team, "同僚") }
  let(:record) do
    team.records.create!(title: "時計の動作確認", opened_by_membership: owner, origin: "consultation", status: "open")
  end
  let(:editor_path) { edit_team_record_progress_note_path(team, record, sort: "title") }
  let(:details_path) { team_record_path(team, record, sort: "title") }
  let(:draft_body) { "部品番号を照会中です。" }
  let(:shared_body) { "適合する部品番号を確認しました。" }

  context "相談者が途中経過を記録するとき" do
    before { log_in(owner) }

    it "一覧の並び順を引き継ぎ、下書きを何度開き直しても同僚には表示しない" do
      get details_path
      link = html.css("a").find { |a| a["href"] == editor_path }
      expect(link).to be_present
      get link["href"]
      form_url = team_record_progress_note_path(team, record, sort: "title")
      form = html.at_css("form[action='#{form_url}']")
      expect(form.css("[name='operation']").map { |button| button["value"] }).to contain_exactly("draft", "share")

      submit_note("draft", draft_body, revision)
      expect(response).to redirect_to(editor_path)
      follow_redirect!
      expect(editor_text).to eq(draft_body)
      submit_note("draft", "#{draft_body}明日届きます。", revision)
      expect(response).to redirect_to(editor_path)

      log_out
      log_in(owner)
      get editor_path
      expect(editor_text).to eq("#{draft_body}明日届きます。")
      log_out
      log_in(colleague)
      get details_path
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include(draft_body, editor_path)
      get team_records_path(team)
      expect(response.body).not_to include(draft_body)
      expect(record.record_entries).to be_empty
    end

    it "共有する操作でのみ経過を公開し、原文と著者を保って相談を続けられる" do
      get editor_path
      submit_note("draft", draft_body, revision)
      follow_redirect!
      submit_note("share", shared_body, revision)
      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(details_path)
      entry = record.record_entries.sole
      expect(entry).to have_attributes(kind: "progress", author_membership: owner, author_name: owner.user.display_name)
      expect(entry.entry_versions.sole).to have_attributes(version_no: 1, body: shared_body, editor_membership: owner)
      expect(record.reload.status).to eq("open")
      expect(Draft.where(record: record, purpose: "progress")).to be_empty

      get editor_path
      expect(editor_text).to be_empty
      submit_note("share", "翌日の動作も確認しました。", revision)
      expect(response).to redirect_to(details_path)
      log_out
      log_in(colleague)
      get details_path
      section = html.css("section").find { |s| s.at_css("h2")&.text&.strip == "対応経過" }
      expect(section.text).to include(shared_body, "翌日の動作も確認しました。", owner.user.display_name)
      expect(response.body).not_to include(draft_body)
      expect(record.record_entries.count).to eq(2)
    end

    it "古い画面から保存・共有しても最新の下書きを上書きせず、共有を再送しても経過を増やさない" do
      get editor_path
      old_revision = revision
      submit_note("draft", draft_body, old_revision)
      follow_redirect!
      current_revision = revision
      %w[draft share].each do |op|
        submit_note(op, "古い画面の文", old_revision)
        expect(response).to have_http_status(:conflict)
      end
      get editor_path
      expect(editor_text).to eq(draft_body)
      submit_note("share", shared_body, current_revision)
      expect(response).to redirect_to(details_path)
      submit_note("share", shared_body, current_revision)
      expect(response).to have_http_status(:conflict)
      expect(record.record_entries.count).to eq(1)
      get editor_path
      expect(editor_text).to be_empty
    end

    it "空白だけの本文や用途が不明な保存では、下書き・共有済みの経過を変更しない" do
      get editor_path
      submit_note("share", shared_body, revision)
      get editor_path
      submit_note("draft", draft_body, revision)
      follow_redirect!
      current_revision = revision
      submit_note("share", "　 ", current_revision)
      expect(response).to have_http_status(:unprocessable_content)
      submit_note("invalid", "経過", current_revision)
      expect(response).to have_http_status(:unprocessable_content)
      get editor_path
      expect(editor_text).to eq(draft_body)
      expect(record.record_entries.sole.entry_versions.sole.body).to eq(shared_body)
    end

    it "完結した相談と直接共有の記録はメモの編集対象にならない" do
      record.update!(status: "completed")
      expect_editor_denied(team)
      record.update!(origin: "direct_share", status: "open")
      expect_editor_denied(team)
      expect(record.record_entries).to be_empty
    end
  end

  it "同じチームの別メンバーが編集URLへ直接アクセスしても本人の下書きを読み書きできない" do
    log_in(owner)
    get editor_path
    submit_note("draft", draft_body, revision)
    log_out
    log_in(colleague)
    expect_editor_denied(team)
    log_out
    log_in(owner)
    get editor_path
    expect(editor_text).to eq(draft_body)
    expect(record.record_entries).to be_empty
  end

  it "別のチームの利用者には編集画面と書き込みを許可しない" do
    other_team = Team.create!(name: "別チーム")
    log_in(add_member(other_team, "外部の人"))
    expect_editor_denied(team)
    expect_editor_denied(other_team)
    expect(record.record_entries).to be_empty
  end

  it "未ログインなら編集画面も書き込みもログイン画面へ戻す" do
    get editor_path
    expect(response).to redirect_to(new_session_path)
    submit_note("share", shared_body, "0")
    expect(response).to redirect_to(new_session_path)
    expect(record.record_entries).to be_empty
  end

  def html
    Nokogiri::HTML(response.body)
  end

  def revision
    html.at_css("input[name='progress_note[revision]']")["value"]
  end

  def editor_text
    html.at_css("textarea[name='progress_note[body]']").text.delete_prefix("\n")
  end

  def submit_note(operation, body, rev, group: team)
    path = team_record_progress_note_path(group, record, sort: "title")
    patch path, params: { operation: operation, progress_note: { body: body, revision: rev } }
  end

  def expect_editor_denied(group)
    get edit_team_record_progress_note_path(group, record)
    expect_private_draft_hidden
    %w[draft share].each do |op|
      submit_note(op, "この文は保存しない", "0", group: group)
      expect_private_draft_hidden
    end
  end

  def expect_private_draft_hidden
    expect(response).to have_http_status(:not_found)
    expect(response.body).not_to include(draft_body)
  end

  def add_member(group, name)
    user = create(:user, display_name: name, email_verified_at: Time.current)
    group.memberships.create!(user: user, role: "member", joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end

  def log_in(member)
    post session_path, params: { email: member.user.email, password: member.user.password }
    expect(response).to redirect_to(account_path)
  end

  def log_out
    delete session_path
  end
end
