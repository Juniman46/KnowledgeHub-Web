require "rails_helper"

RSpec.describe "新規相談を書きながら過去の記録を読む", type: :request do
  let(:team) { Team.create!(name: "東スタジオ") }
  let(:reader) { join(team, "ナオ") }
  let(:author) { join(team, "ユイ") }
  let(:record) do
    team.records.create!(title: "3番のスプリングの異音", opened_by_membership: author,
                         origin: "consultation", status: "open")
  end
  let(:url) { reader_team_record_path(team, record) }
  let(:reply_url) { team_record_replies_path(team, record) }

  before { post session_path, params: { email: reader.user.email, password: reader.user.password } }

  it "原文・返信・公開した対応メモの全文だけを安全に表示し、返信先を返す" do
    body = "カタンと鳴るんです。<script>質問</script>" * 12
    original = publish("original", body)
    publish("reply", "点検してもらおう", reader)
    publish("progress", "連絡しました")
    Draft.progress_for(record, author).update!(body: "非公開の下書き")
    publish("outcome", "未確定の結果")
    get url, as: :json
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(response.parsed_body).to include("title" => record.title, "status" => "open")
    expect(response.parsed_body.fetch("reply")).to include("url" => reply_url, "key" => be_present)
    expect(html.text).to include(body, "ユイ", "ナオ", "点検してもらおう", "連絡しました")
    expect(html.text).not_to include("非公開の下書き", "未確定の結果")
    expect(html.at_css("time")["datetime"]).to eq(original.published_at.iso8601)
    expect(html.css("a, form, button, script")).to be_empty
  end

  it "完結後は訂正済みの原文、対応結果と追記を表示し、返信先を返さない" do
    original = publish("original", "訂正前")
    original.correct_body!(member: author, body: "ペダルの異音", base_version: 1)
    record.update!(status: "completed")
    publish("outcome", "点検済み")
    publish("addendum", "再発はありません")
    get url, as: :json
    expect(response.parsed_body).to include("status" => "completed", "reply" => nil)
    expect(html.text).to include("ペダルの異音", "点検済み", "再発はありません")
    expect(html.text).not_to include("訂正前")
  end

  it "写真は同じチームの認可付きURLで表示し、別タブを開かない" do
    publish("original", "写真を添付しました")
    path = Rails.root.join("spec/fixtures/files/portrait_equipment.png")
    photo = Photo.store!(record, Rack::Test::UploadedFile.new(path, "image/png"))
    get url, as: :json
    expect(html.at_css("img")["src"]).to eq(team_record_photo_path(team, record, photo))
    expect(html.at_css("a")).to be_nil
  ensure
    photo&.image&.purge
  end

  it "相談者自身に返信先を渡さず、直接の投稿も許可しない" do
    record.update!(opened_by_membership: reader)
    get url, as: :json
    expect(response.parsed_body["reply"]).to be_nil
    expect { reply("自分宛て") }.not_to change(RecordEntry, :count)
    expect(response).to have_http_status(:not_found)
  end

  it "相談中または完結済みの同じチームの相談だけを開く" do
    another = Team.create!(name: "別店舗")
    foreign = another.records.create!(title: "他店", opened_by_membership: join(another, "ミナ"),
                                      origin: "consultation", status: "open")
    get reader_team_record_path(team, foreign), as: :json
    expect(response).to have_http_status(:not_found)
    [ { status: "draft" }, { status: "withdrawn" }, { status: "completed", origin: "direct_share" } ].each do |attrs|
      record.update!(attrs)
      get url, as: :json
      expect(response).to have_http_status(:not_found)
      expect(response.body).not_to include(record.title)
    end
  end

  it "体験の所有者でない場合、退会時、初回案内前と未ログイン時の閲覧を防ぐ" do
    team.update!(trial_owner: author.user)
    get url, as: :json
    expect(response).to have_http_status(:not_found)
    team.update!(trial_owner: reader.user)
    reader.update!(left_at: Time.current)
    get url, as: :json
    expect(response).to have_http_status(:not_found)
    reader.update!(left_at: nil, welcome_seen_at: nil)
    get url, as: :json
    expect(response).to redirect_to(team_welcome_path(team))
    delete session_path
    get url, as: :json
    expect(response).to redirect_to(new_session_path)
  end

  it "読んでいる相談に一度だけ返信し、原文と返信をログに出さない" do
    marker = "PrivateReply#{SecureRandom.hex(8)}"
    publish("original", "本文#{marker}")
    logs = capture_request_logs do
      get url, as: :json
      key = response.parsed_body.dig("reply", "key")
      expect { 2.times { reply(marker, key) } }.to change(RecordEntry, :count).by(1)
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq("notice" => "返信を投稿しました。")
      get url, as: :json
      expect(html.text).to include(marker)
    end
    expect(record.replies.sole.author_membership_id).to eq(reader.id)
    expect(logs.include?(marker)).to be(false)
  end

  it "通信失敗後などに同じ送信キーで別の本文を送っても、成功扱いにしない" do
    get url, as: :json
    key = response.parsed_body.dig("reply", "key")
    reply("担当者に確認中です", key)
    expect { reply("対応しました", key) }.not_to change(RecordEntry, :count)
    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body).to include("key_used" => true)
    expect(response.parsed_body.fetch("errors").first).to include("別の内容")
    expect(record.replies.sole.latest_version.body).to eq("担当者に確認中です")
  end

  it "不正入力・相談の完結・取り下げに応じて既存の返信条件を適用する" do
    get url, as: :json
    key = response.parsed_body.dig("reply", "key")
    reply("  ", key)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body.fetch("errors")).to be_present
    record.update!(status: "completed")
    reply("点検します", key)
    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body.fetch("errors").first).to include("完結")
    record.update!(status: "withdrawn")
    reply("点検します", key)
    expect(response).to have_http_status(:not_found)
    expect(record.replies).to be_empty
  end

  def join(group, name)
    user = create(:user, display_name: name, email_verified_at: Time.current)
    group.memberships.create!(user: user, role: "member", joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end

  def publish(kind, body, member = author)
    RecordEntry.publish!(record: record, membership: member, kind: kind, body: body)
  end

  def html
    Nokogiri::HTML.fragment(response.parsed_body.fetch("html"))
  end

  def reply(body, key = SecureRandom.uuid)
    post reply_url, params: { reply: { body: body, submission_key: key } }, as: :json
  end
end
