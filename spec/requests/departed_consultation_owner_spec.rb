require "rails_helper"

RSpec.describe "相談者の退会後の代理完結", type: :request do
  let(:team) { Team.create!(name: "備品チーム") }
  let(:password) { "team-test-passphrase" }
  let(:owner) { join("相談者") }
  let(:replier) { join("回答者") }
  let(:other) { join("別の回答者") }
  let(:representative) { join("チーム代表", role: "representative") }
  let(:result) { "交換窓口を確認しました。" }
  let(:record) do
    category = Category.find_or_create_by!(name: "設備・備品")
    ConsultationForm.new(title: "交換窓口の相談", body: "部品をどう交換しますか。", category_id: category.id,
                         submission_key: SecureRandom.uuid).save!(owner)
  end

  it "相談者が在籍する間は最後の回答者にも代理完結を許さず、退会後は同じ人が完結できる" do
    publish(replier, "reply", "窓口があります。")
    sign_in(replier)
    expect_denied
    owner.update!(left_at: Time.current)
    get team_record_path(team, record)
    expect(response.body).to include("代理で完結できます")
    get new_team_record_outcome_path(team, record)
    expect(response.body).to include("あなたの名前が記録されます")
    expect { 2.times { submit } }.to change(RecordEntry, :count).by(1)
    expect(response).to redirect_to(team_record_path(team, record))
    expect(record.reload.outcome_entry.author_membership).to eq(replier)
  end

  it "最後の回答者が変わったとき、以前に開いた完結フォームから確定できない" do
    first = publish(replier, "reply", "最初の返信")
    owner.update!(left_at: Time.current)
    sign_in(replier)
    get new_team_record_outcome_path(team, record)
    expect(response).to have_http_status(:ok)
    previous_form = review_token
    last = publish(other, "reply", "次の返信")
    last.update!(published_at: first.published_at)
    submit_review(previous_form)
    expect(response).to have_http_status(:conflict)
    expect(response.body).to include("完結できる担当者が変わりました", result)
    expect(record.reload.status).to eq("open")
    expect_denied
    sign_in(other)
    submit
    expect(response).to have_http_status(:see_other)
  end

  it "他人・別相談の確認情報を使えず、代理人が退会した後も入力画面へは戻らない" do
    publish(replier, "reply", "窓口があります。")
    owner.update!(left_at: Time.current)
    sign_in(replier)
    get new_team_record_outcome_path(team, record)
    marker = review_token
    sign_in(other)
    submit_review(marker)
    expect(response).to have_http_status(:not_found)
    sign_in(replier)
    second = team.records.create!(opened_by_membership: representative, title: "別の相談",
                                  origin: "consultation", status: "open")
    post team_record_outcome_path(team, second), params: { outcome: { body: result, reply_review: marker } }
    expect(response).to have_http_status(:not_found)
    replier.update!(left_at: Time.current)
    submit_review(marker)
    expect(response).to have_http_status(:not_found)
    expect(record.reload.status).to eq("open")
  end

  it "返信が0件なら代表者が完結でき、一般メンバー、再参加した元の相談者には権限が移らない" do
    record
    owner.update!(left_at: Time.current)
    sign_in(other)
    expect_denied
    rejoined = team.memberships.create!(user: owner.user, role: "member", joined_at: Time.current,
                                        welcome_seen_at: Time.current)
    sign_in(rejoined)
    expect_denied
    sign_in(representative)
    submit
    expect(record.reload.outcome_entry.author_membership).to eq(representative)
  end

  it "代表者は退会者の個人下書きを読めず、共有済み経過と相談者の当時の署名だけを読める" do
    publish(owner, "progress", "公開済みの経過")
    Draft.progress_for(record, owner).update!(body: "本人だけの伝言")
    owner.user.update!(display_name: "新しい名前")
    owner.update!(left_at: Time.current)
    sign_in(representative)
    get edit_team_record_progress_note_path(team, record)
    expect(response).to have_http_status(:not_found)
    get team_record_path(team, record)
    expect(response.body).to include("相談者（退会）", "公開済みの経過")
    expect(response.body).not_to include("新しい名前", "本人だけの伝言", "下書きを開く")
    get new_team_record_outcome_path(team, record)
    expect(response.body).not_to include("本人だけの伝言")
  end

  it "代理完結後に担当者が改名・退会しても、一覧と詳細で当時の署名と役割を区別できる" do
    publish(replier, "reply", "返信の本文")
    owner.update!(left_at: Time.current)
    sign_in(replier)
    submit
    publish(replier, "addendum", "追記の本文")
    replier.user.update!(display_name: "改名後")
    replier.update!(left_at: Time.current)
    sign_in(other)
    get team_record_path(team, record)
    expect(response.body).to include("相談者（退会）", "代理で完結した人", "回答者（退会）")
    expect(response.body).not_to include("改名後")
    get team_records_path(team)
    expect(Nokogiri::HTML(response.body).css(".record-entry-meta, .record-addendum").map(&:text))
      .to all(include("回答者（退会）"))
  end

  it "ほかの代理人が同じ本文を送信しても、実際に完結した人を変更しない" do
    publish(replier, "reply", "点検します。")
    owner.update!(left_at: Time.current)
    sign_in(replier)
    submit
    sign_in(representative)
    expect { submit }.not_to change(RecordEntry, :count)
    expect(response).to have_http_status(:conflict)
    expect(record.reload.outcome_entry.author_membership).to eq(replier)
  end

  it "退会した相談者の未確定の旧結果があるときは、元の版と代理人の確定版を分けて保持する" do
    pending = publish(owner, "outcome", result)
    owner.update!(left_at: Time.current)
    sign_in(representative)
    submit
    expect(record.reload).to be_completed
    expect(record.outcome_entry).to eq(pending)
    expect(pending.reload).to have_attributes(author_membership: representative, author_name: "チーム代表")
    expect(pending.entry_versions.order(:version_no).pluck(:body, :editor_membership_id))
      .to eq([ [ result, owner.id ], [ result, representative.id ] ])
  end

  it "代理人が結果を訂正した後も本人の完結再送を識別し、履歴には公開した版だけを残す" do
    entry = publish(owner, "outcome", "完結前の非公開文")
    publish(replier, "reply", "窓口を確認中です。")
    owner.update!(left_at: Time.current)
    sign_in(representative)
    submit
    history = team_record_entry_correction_path(team, record, entry)
    patch history, params: { correction: { body: "担当窓口を確認しました。", base_version: 2 } }
    expect(response).to have_http_status(:see_other)
    expect { submit }.not_to change(EntryVersion, :count)
    expect(response).to have_http_status(:see_other)
    sign_in(replier)
    expect { submit }.not_to change(EntryVersion, :count)
    expect(response).to have_http_status(:conflict)
    get history
    expect(response.body).to include(result, "担当窓口を確認しました。", "チーム代表")
    expect(response.body).not_to include("完結前の非公開文")
  end

  def join(name, role: "member")
    user = create(:user, display_name: name, password: password, email_verified_at: Time.current)
    team.memberships.create!(role: role, user: user, joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end

  def sign_in(member)
    delete session_path
    post session_path, params: { email: member.user.email, password: password }
    expect(response).to redirect_to(account_path)
  end

  def publish(member, kind, body)
    RecordEntry.publish!(record: record, membership: member, kind: kind, body: body)
  end

  def submit
    get new_team_record_outcome_path(team, record)
    submit_review(review_token)
  end

  def review_token
    Nokogiri::HTML(response.body).at_css("input[name='outcome[reply_review]']")&.[]("value")
  end

  def submit_review(marker)
    post team_record_outcome_path(team, record), params: { outcome: { body: result, reply_review: marker } }
  end

  def expect_denied
    get new_team_record_outcome_path(team, record)
    expect(response).to have_http_status(:not_found)
    expect { submit }.not_to change(RecordEntry, :count)
    expect(response).to have_http_status(:not_found)
  end
end
