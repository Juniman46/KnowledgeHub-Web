require "rails_helper"

RSpec.describe "相談の取り下げ", type: :request do
  include ActiveJob::TestHelper

  let(:team) { Team.create!(name: "設備チーム") }
  let(:author) { new_member }
  let(:reader) { new_member }
  let(:category) { Category.find_or_create_by!(name: "設備・備品") }
  let(:record) { new_consultation("貸出時計の電池交換") }
  let(:filters) { { category_id: category.id, sort: "title", q: "電池" } }
  let(:detail_path) { team_record_path(team, record, filters) }
  let(:withdrawal_path) { team_record_withdrawal_path(team, record, filters) }
  let(:advice) { "棚に予備があります。#{SecureRandom.hex(6)}" }

  before { sign_in(author) }

  it "本人は確認画面で影響を読んで戻り、同じ相談と仲間の返信を読み返せる" do
    publish("reply", reader, "倉庫に電池があります。")
    get detail_path
    expect(link("この相談を取り下げる")).to eq(withdrawal_path)
    get withdrawal_path
    expect(response.body).to include("元に戻せません", record.title)
    get link("取り下げずに相談へ戻る")
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(record.title, "倉庫に電池があります。")
    expect(record.reload.status).to eq("open")
  end

  it "完結済みの相談を取り下げると、一覧と検索から消え、詳細・写真・サムネイルを旧URLで開けない" do
    prepare_completed_consultation
    photo = attach_photo
    paths = [ detail_path, team_record_photo_path(team, record, photo),
              thumbnail_team_record_photo_path(team, record, photo) ]
    get paths.last
    expect(response).to have_http_status(:ok)
    keys = [ photo.storage_key, photo.image.variant(:thumbnail).processed.key ]
    title = record.title
    token = confirmation
    perform_enqueued_jobs { delete withdrawal_path, params: { confirmation: token } }
    expect(response).to redirect_to(team_records_path(team, filters))
    follow_redirect!
    expect(response.body).to include("相談を取り下げました。")
    expect(response.body).not_to include(title)
    expect(keys.map { |key| ActiveStorage::Blob.service.exist?(key) }).to eq([ false, false ])
    expect_erased
    sign_in(reader)
    expect_gone(paths, title)
    get team_records_path(team)
    expect(response.body).not_to include(title)
    get team_records_path(team, filters)
    expect(response.body).not_to include(title)
  end

  it "画像削除が一時的に失敗しても、取り下げ済みの相談を成功として返し、画像の削除を再試行する" do
    photo = attach_photo
    key = photo.storage_key
    service = photo.image.blob.service
    first_attempt = true
    allow(service).to receive(:delete).and_wrap_original do |method, path|
      if path == key && first_attempt
        first_attempt = false
        raise IOError, "temporary storage failure"
      end
      method.call(path)
    end
    delete withdrawal_path, params: { confirmation: confirmation }
    expect(response).to redirect_to(team_records_path(team, filters))
    expect(service.exist?(key)).to be(false)
    get detail_path
    expect(response).to have_http_status(:not_found)
  end

  it "別の相談の確認情報や新しい返信より前の確認情報では取り下げず、新しい確認を受け付ける" do
    token = confirmation
    second = new_consultation("別の時計")
    delete team_record_withdrawal_path(team, second), params: { confirmation: token }
    expect(response).to have_http_status(:unprocessable_content)
    publish("reply", reader, "追加の返信")
    delete withdrawal_path, params: { confirmation: token }
    expect(response).to have_http_status(:unprocessable_content)
    expect(record.reload.status).to eq("open")
    delete withdrawal_path, params: { confirmation: confirmation }
    expect(response).to have_http_status(:see_other)
    expect(team.records.sole).to eq(second)
  end

  it "確定後に取り下げ・元の相談投稿・返信を再送しても内容が復活しない" do
    token = confirmation
    form = { "membership_id" => author.id, "category_id" => category.id, "title" => record.title,
             "body" => "電池を交換したいです。", "submission_key" => record.submission_key }
    signed_form = Rails.application.message_verifier(:consultation).generate(form)
    delete withdrawal_path, params: { confirmation: token }
    delete withdrawal_path, params: { confirmation: token }
    expect(response).to have_http_status(:not_found)
    post consult_team_records_path(team), params: { confirmation: signed_form }
    expect(response).to have_http_status(:not_found)
    sign_in(reader)
    post team_record_replies_path(team, record), params: { reply: { body: "返信", submission_key: SecureRandom.uuid } }
    expect(response).to have_http_status(:not_found)
    expect(team.records.reload).to be_empty
    expect(record.record_entries.reload).to be_empty
  end

  it "確認後に下書きを作成・更新すると、本人がもう一度確認するまで新しい本文を残す" do
    first = confirmation
    published_at = record.reload.updated_at
    draft = Draft.create!(record: record, owner_membership: author, purpose: "progress", body: "途中の対応")
    delete withdrawal_path, params: { confirmation: first }
    expect(response).to have_http_status(:unprocessable_content)
    second = confirmation
    draft.update!(body: "対応を確認中")
    delete withdrawal_path, params: { confirmation: second }
    expect(response).to have_http_status(:unprocessable_content)
    expect(draft.reload.body).to eq("対応を確認中")
    expect(record.reload.updated_at).to eq(published_at)
    delete withdrawal_path, params: { confirmation: confirmation }
    expect(response).to have_http_status(:see_other)
    expect(Draft.exists?(draft.id)).to be(false)
  end

  it "相談文の訂正前後の版を取り下げ、旧履歴と訂正画面からも読み書きできなくする" do
    entry = record.original_entry
    history = team_record_entry_correction_path(team, record, entry)
    edit = edit_team_record_entry_correction_path(team, record, entry)
    changed = "電池の規格を確認しました。#{SecureRandom.hex(6)}"
    patch history, params: { correction: { body: changed, base_version: "1" } }
    get history
    expect(response.body).to include(changed, "電池を交換したいです。")
    delete withdrawal_path, params: { confirmation: confirmation }
    expect(response).to have_http_status(:see_other)
    [ history, edit ].each do |path|
      get path
      expect(response).to have_http_status(:not_found)
      expect(response.body).not_to include(changed)
    end
    patch history, params: { correction: { body: changed, base_version: "2" } }
    expect(response).to have_http_status(:not_found)
    expect(EntryVersion.exists?(entry_id: entry.id)).to be(false)
  end

  it "チーム代表や他のメンバーには本人の確認リンクを表示せず、確認画面と確定も受け付けない" do
    token = confirmation
    reader.update!(role: "representative")
    sign_in(reader)
    get detail_path
    expect(link("この相談を取り下げる")).to be_nil
    get withdrawal_path
    expect(response).to have_http_status(:not_found)
    delete withdrawal_path, params: { confirmation: token }
    expect(response).to have_http_status(:not_found)
    expect(record.reload.status).to eq("open")
  end

  it "直接共有した記録と、確認後に退会した本人は取り下げの対象外" do
    token = confirmation
    record.update!(origin: "direct_share", status: "completed")
    delete withdrawal_path, params: { confirmation: token }
    expect(response).to have_http_status(:not_found)
    record.update!(origin: "consultation")
    author.update!(left_at: Time.current)
    delete withdrawal_path, params: { confirmation: token }
    expect(response).to have_http_status(:not_found)
    expect(record.reload.status).to eq("completed")
  end

  def sign_in(member)
    delete session_path
    post session_path, params: { email: member.user.email, password: member.user.password }
    expect(response).to redirect_to(account_path)
  end

  def new_member
    user = create(:user, email_verified_at: Time.current)
    team.memberships.create!(user: user, role: "member", joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end

  def new_consultation(title)
    item = team.records.create!(title: title, origin: "consultation", status: "open",
                                opened_by_membership: author, submission_key: SecureRandom.uuid)
    item.record_categories.create!(category: category, is_primary: true)
    RecordEntry.publish!(record: item, membership: author, kind: "original", body: "電池を交換したいです。")
    item
  end

  def publish(kind, member, body)
    RecordEntry.publish!(record: record, membership: member, kind: kind, body: body)
  end

  def prepare_completed_consultation
    publish("reply", reader, advice)
    publish("progress", author, "棚を確認しました。")
    publish("outcome", author, "予備を見つけました。")
    note = publish("addendum", reader, "別の時計でも使えました。")
    record.update!(status: "completed")
    HelpfulReaction.create!(record_entry: note, membership: reader)
    Draft.create!(record: record, owner_membership: author, purpose: "progress", body: "下書き")
  end

  def attach_photo
    source = Rails.root.join("spec/fixtures/files/portrait_equipment.png")
    Photo.store!(record, Rack::Test::UploadedFile.new(source, "image/png"))
  end

  def link(label)
    Nokogiri::HTML(response.body).css("a").find { |element| element.text.strip == label }&.[]("href")
  end

  def confirmation
    get withdrawal_path
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body).at_css("input[name='confirmation']")["value"]
  end

  def expect_erased
    expect(record.reload).to have_attributes(
      status: "withdrawn", title: "取り下げ済み", photo: nil, record_entries: be_empty, record_categories: be_empty
    )
    expect(Draft.where(record: record)).to be_empty
    expect([ EntryVersion.count, HelpfulReaction.count ]).to eq([ 0, 0 ])
  end

  def expect_gone(paths, title)
    paths.each do |path|
      get path
      expect(response).to have_http_status(:not_found)
      expect(response.body).not_to include(title, advice)
    end
  end
end
