require "rails_helper"
require "digest"
require "stringio"

RSpec.describe "相談への写真添付", type: :request do
  include ActiveJob::TestHelper

  let(:team) { Team.create!(name: "写真テスト") }
  let(:category) { Category.find_or_create_by!(name: "設備・備品") }
  let(:user) { create(:user, email_verified_at: Time.current) }
  let!(:membership) { join_team(user) }
  let(:portrait) { Rails.root.join("spec/fixtures/files/portrait_equipment.png").binread }
  let(:draft) do
    get ask_team_records_path(team)
    input_fields(Nokogiri::HTML(response.body))
  end

  before { sign_in(user) }
  after { team.records.each { |record| record.photo&.image&.purge } }

  it "写真情報と本文をJSONで確認しても、記録・写真・添付・blobを作成しない" do
    expect { confirm_preview(portrait) }.not_to(change { stored_counts })
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include("confirmation" => be_present, "category" => category.name)
  end

  it "入力不備のJSON確認はエラーを返し、記録を保存しない" do
    expect { confirm_preview(portrait, body: "") }.not_to(change { stored_counts })
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body.fetch("errors")).to be_present
    expect(response.parsed_body).not_to have_key("confirmation")
  end

  it "最終投稿で写真と原文を保存し、再送でも同じ記録と写真に戻る" do
    token = confirmed_token(portrait)
    counts = stored_counts
    submit_photo(token, upload(portrait))
    expect(stored_counts).to eq(counts.map(&:succ))
    record = team.records.sole
    photo = record.photo
    expect(response).to redirect_to(team_record_path(team, record))
    expect(record.original_entry.latest_version.body).to eq(draft.fetch(:body))
    expect(photo.storage_key).to eq(photo.image.blob.key)
    expect(photo.image.download).to eq(portrait)
    expect { submit_photo(token, upload(portrait)) }.not_to(change { stored_counts })
    expect(response).to redirect_to(team_record_path(team, record))
  end

  it "写真を選ばないmultipartフォームでも本文だけの投稿ができる" do
    token = confirmed_token
    photo_counts = stored_counts.last(3)
    # A browser sends an unselected file input with an empty filename.
    submit_photo(token, upload("", filename: "", mime: "application/octet-stream"))
    record = team.records.sole
    expect(response).to redirect_to(team_record_path(team, record))
    expect(record.photo).to be_nil
    expect(stored_counts.last(3)).to eq(photo_counts)
  end

  it "写真対応前に発行されたテキストだけの確認トークンでも確定できる" do
    original_fields = draft.stringify_keys.merge("membership_id" => membership.id)
    old_token = Rails.application.message_verifier(:consultation).generate(original_fields)
    post consult_team_records_path(team), params: { confirmation: old_token }
    expect(response).to redirect_to(team_record_path(team, team.records.sole))
    expect(team.records.sole.photo).to be_nil
  end

  it "表題順の一覧から写真を投稿した後、詳細から同じ並び順に戻れる" do
    get ask_team_records_path(team, sort: "title")
    page = Nokogiri::HTML(response.body)
    confirm_path = page.at_css("textarea").ancestors("form").first["action"]
    final_path = page.at_css("form#consultation-post")["action"]
    fields = input_fields(page).merge(photo_digest: Digest::SHA256.hexdigest(portrait))
    post confirm_path, params: { consultation: fields }, as: :json
    token = response.parsed_body.fetch("confirmation")
    post final_path, params: { confirmation: token, consultation: { photo: upload(portrait) } }
    expect(response).to redirect_to(team_record_path(team, team.records.sole, sort: "title"))
    follow_redirect!
    back = Nokogiri::HTML(response.body).at_css("a.records-back")["href"]
    expect(back).to eq(team_records_path(team, sort: "title", anchor: "record_#{team.records.sole.id}"))
  end

  it "確認画面の写真を送らなかった場合や別の写真を送った場合は確定しない" do
    token = confirmed_token(portrait)
    different_photo = Rails.root.join("script/fixtures/issue_36_equipment.png").binread
    [ nil, upload(different_photo) ].each do |file|
      expect { submit_photo(token, file) }.not_to(change { stored_counts })
      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  it "写真なしで確認したあとに写真を追加しても確定しない" do
    token = confirmed_token
    expect { submit_photo(token, upload(portrait)) }.not_to(change { stored_counts })
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "PNGと表示された通常のテキストファイルは拒否し、修正用フォームに相談文を残す" do
    text = "Equipment maintenance notes"
    token = confirmed_token(text)
    expect { submit_photo(token, upload(text)) }.not_to(change { stored_counts })
    expect(response).to have_http_status(:unprocessable_content)
    expect(Nokogiri::HTML(response.body).at_css("textarea").text.delete_prefix("\n")).to eq(draft.fetch(:body))
  end

  it "5 MiBを超えるファイルは、写真も本文も保存しない" do
    large = portrait.ljust(5.megabytes + 1, "\x00")
    token = confirmed_token(large)
    expect { submit_photo(token, upload(large)) }.not_to(change { stored_counts })
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "確認後に退会した投稿者は写真や相談を保存できない" do
    token = confirmed_token(portrait)
    membership.update!(left_at: Time.current)
    expect { submit_photo(token, upload(portrait)) }.not_to(change { stored_counts })
    expect(response).to have_http_status(:not_found)
  end

  it "ストレージが書き込み直後に失敗しても、記録と画像ファイルを一緒に片付ける" do
    token = confirmed_token(portrait)
    counts = stored_counts
    service = ActiveStorage::Blob.service
    stored_key = nil
    allow(service).to receive(:upload).and_wrap_original do |upload_method, key, io, **options|
      upload_method.call(key, io, **options)
      stored_key = key
      expect(service.exist?(key)).to be(true)
      raise IOError, "interrupted after upload"
    end

    expect { submit_photo(token, upload(portrait)) }.to raise_error(IOError, "interrupted after upload")
    expect(stored_counts).to eq(counts)
    expect(stored_key).to be_present
    expect(service.exist?(stored_key)).to be(false)
  end

  context "投稿済みの写真" do
    let(:reader) { create(:user, email_verified_at: Time.current) }
    let(:record) { team.records.sole }
    let(:photo_path) { team_record_photo_path(team, record, record.photo) }
    let(:thumbnail_path) { thumbnail_team_record_photo_path(team, record, record.photo) }
    let(:removal_path) { removal_team_record_photo_path(team, record, record.photo) }

    before do
      submit_photo(confirmed_token(portrait), upload(portrait))
      delete session_path
    end

    it "同じチームの閲覧者には、詳細画面の画像URLから元のバイトを非共有・非キャッシュで返す" do
      join_team(reader)
      sign_in(reader)
      get team_record_path(team, record)
      expect(Nokogiri::HTML(response.body).at_css("img[src='#{photo_path}']")).to be_present
      get photo_path
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("image/png")
      expect(response.headers.fetch("Content-Disposition")).to start_with("inline")
      expect(response.headers.fetch("Cache-Control")).to include("private", "no-store")
      expect(response.body.b).to eq(portrait)
    end

    it "一覧は有効なチームメンバーに縦横比を保った小さい画像を配信する" do
      join_team(reader)
      sign_in(reader)
      get team_records_path(team)
      expect(Nokogiri::HTML(response.body).at_css("img[src='#{thumbnail_path}']")).to be_present
      get thumbnail_path
      expect(response).to have_http_status(:ok)
      expect(response.headers.fetch("Cache-Control")).to include("private", "no-store")
      expect(response.media_type).to eq("image/png")
      expect(response.body.b).to start_with("\x89PNG\r\n\x1a\n".b)
      # A PNG stores its IHDR width and height as two network-order integers.
      expect(response.body.byteslice(16, 8).unpack("NN")).to eq([ 120, 240 ])
    end

    { photo_path: "原寸", thumbnail_path: "一覧用" }.each do |route, size|
      it "未ログイン、未所属、別チーム所属、退会済みの閲覧者には#{size}画像を返さない" do
        path = public_send(route)
        get path
        expect(response).to redirect_to(new_session_path)
        sign_in(reader)
        get path
        expect(response).to have_http_status(:not_found)
        join_team(reader, Team.create!(name: "他店舗"))
        get path
        expect(response).to have_http_status(:not_found)

        former_membership = join_team(reader)
        former_membership.update!(left_at: Time.current)
        get path
        expect(response).to have_http_status(:not_found)
      end
    end

    it "両チームに所属していても、別チームの経路では原寸画像も一覧用画像も取得できない" do
      other_team = Team.create!(name: "別の店舗")
      join_team(reader)
      join_team(reader, other_team)
      sign_in(reader)
      [ team_record_photo_path(other_team, record, record.photo),
        thumbnail_team_record_photo_path(other_team, record, record.photo) ].each do |path|
        get path
        expect(response).to have_http_status(:not_found)
      end
    end

    context "投稿後の写真の取り外し" do
      before { sign_in(user) }

      it "取り外し確認をキャンセルすると写真と一覧用画像を引き続き読める" do
        get removal_path
        page = Nokogiri::HTML(response.body)
        get page.css("a").find { |link| link.text == "キャンセル" }["href"]
        expect(Nokogiri::HTML(response.body).at_css("img[src='#{photo_path}']")).to be_present
        get thumbnail_path
        expect(response).to have_http_status(:ok)
      end

      it "確認なしや不正な確認データでは取り外さない" do
        token = removal_token
        [ nil, "#{token}x" ].each do |invalid|
          delete photo_path, params: { confirmation: invalid }
          expect(response).to have_http_status(:unprocessable_content)
          expect(record.reload.photo).to be_present
        end
      end

      it "投稿者の確認データを受け取っても他のメンバーは同じ写真を外せない" do
        token = removal_token
        delete session_path
        join_team(reader)
        sign_in(reader)
        get team_record_path(team, record)
        expect(Nokogiri::HTML(response.body).at_css("a[href='#{removal_path}']")).to be_nil
        get removal_path
        expect(response).to have_http_status(:not_found)
        delete photo_path, params: { confirmation: token }
        expect(response).to have_http_status(:not_found)
        expect(record.reload.photo).to be_present
      end

      it "確認後に退会した投稿者は再参加しても以前の所属の確認データで取り外せない" do
        token = removal_token
        membership.update!(left_at: Time.current)
        delete photo_path, params: { confirmation: token }
        expect(response).to have_http_status(:not_found)
        join_team(user)
        delete photo_path, params: { confirmation: token }
        expect(response).to have_http_status(:not_found)
        expect(record.reload.photo).to be_present
      end

      it "同じ投稿者の別の写真には取り外しの確認データを使えない" do
        token = removal_token
        get ask_team_records_path(team)
        fields = input_fields(Nokogiri::HTML(response.body)).merge(title: "別の相談")
        confirm_preview(portrait, **fields)
        submit_photo(response.parsed_body.fetch("confirmation"), upload(portrait))
        different = team.records.where.not(id: record.id).sole
        delete team_record_photo_path(team, different, different.photo), params: { confirmation: token }
        expect(response).to have_http_status(:unprocessable_content)
        expect(different.reload.photo).to be_present
        expect(record.reload.photo).to be_present
      end

      it "取り外し後は元のURLが失効し、原文と別メンバーが書いた返信の本文と著者が残る" do
        original = record.original_entry.latest_version
        contributor = join_team(reader)
        reply = add_member_reply(contributor)
        old_urls = [ photo_path, thumbnail_path ]
        get thumbnail_path
        expect(response).to have_http_status(:ok)
        keys = [ record.photo.storage_key, record.photo.image.variant(:thumbnail).processed.key ]
        token = removal_token
        perform_enqueued_jobs do
          delete team_record_photo_path(team, record, record.photo, sort: "title"), params: { confirmation: token }
        end
        expect(response).to redirect_to(team_record_path(team, record, sort: "title"))
        expect(keys.map { |key| ActiveStorage::Blob.service.exist?(key) }).to eq([ false, false ])
        expect(record.reload.photo).to be_nil
        expect(record.original_entry.latest_version).to eq(original)
        expect(original.reload.body).to eq(draft.fetch(:body))
        saved_reply = record.record_entries.find_by!(kind: "reply")
        expect(saved_reply).to have_attributes(author_membership: contributor, latest_version: reply)
        expect(reply.reload.body).to eq("交換部品は棚にあります。")
        old_urls.each do |path|
          get path
          expect(response).to have_http_status(:not_found)
        end
      end
    end
  end

  def removal_token
    get removal_path
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body).at_css("input[name='confirmation']")["value"]
  end

  def add_member_reply(contributor)
    entry = record.record_entries.create!(kind: "reply", author_membership: contributor,
                                          author_name: contributor.user.display_name, published_at: Time.current)
    entry.entry_versions.create!(version_no: 1, body: "交換部品は棚にあります。", editor_membership: contributor)
  end

  def sign_in(person)
    post session_path, params: { email: person.email, password: person.password }
  end

  def join_team(person, target_team = team)
    target_team.memberships.create!(user: person, role: "member", joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end

  def stored_counts
    [ Record, RecordCategory, RecordEntry, EntryVersion,
      Photo, ActiveStorage::Attachment, ActiveStorage::Blob ].map(&:count)
  end

  def input_fields(page)
    key = page.at_css("input[name='consultation[submission_key]']")["value"]
    { category_id: category.id, submission_key: key, title: "器具の留め具", body: "部品の交換を相談します。\n写真を確認してください。" }
  end

  def confirm_preview(bytes = nil, **changes)
    fields = draft.merge(changes)
    fields[:photo_digest] = Digest::SHA256.hexdigest(bytes) if bytes
    post confirm_team_records_path(team), params: { consultation: fields }, as: :json
  end

  def confirmed_token(bytes = nil)
    confirm_preview(bytes)
    expect(response).to have_http_status(:ok)
    response.parsed_body.fetch("confirmation")
  end

  def submit_photo(token, file)
    post consult_team_records_path(team), params: { confirmation: token, consultation: { photo: file } }
  end

  def upload(bytes, filename: "portrait_equipment.png", mime: "image/png")
    Rack::Test::UploadedFile.new(StringIO.new(bytes), mime, true, original_filename: filename)
  end
end
