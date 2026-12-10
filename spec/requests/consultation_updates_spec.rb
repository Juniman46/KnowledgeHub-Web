require "rails_helper"

RSpec.describe "入力中の相談の更新通知", type: :request do
  let(:team) { Team.create!(name: "通知のチーム") }
  let(:author) { join(team) }
  let(:reader) { join(team) }
  let(:record) do
    team.records.create!(title: "設備の点検", opened_by_membership: author, origin: "consultation", status: "open")
  end

  it "現在の相談に届いた他の所属の返信と完結を本文なしで返す" do
    login(author)
    get updates_path
    expect(response.parsed_body).to eq("latest_reply_id" => 0, "completed" => false)
    reply = publish("reply", reader)
    publish("progress", author)
    get updates_path
    expect(response.parsed_body).to eq("latest_reply_id" => reply.id, "completed" => false)
    record.update!(status: "completed")
    get updates_path
    expect(response.parsed_body).to eq("latest_reply_id" => reply.id, "completed" => true)
    expect(response.headers.fetch("Cache-Control")).to include("no-store")
  end

  it "自分が投稿した返信と別の相談には通知しない" do
    other = team.records.create!(title: "別の相談", opened_by_membership: author,
                                 origin: "consultation", status: "open")
    publish("reply", reader)
    RecordEntry.publish!(record: other, membership: author, kind: "reply", body: "異なる案件の助言")
    login(reader)
    get updates_path
    expect(response.parsed_body).to eq("latest_reply_id" => 0, "completed" => false)
  end

  it "未ログインと未確認の所属にはポーリング結果を返さない" do
    get updates_path
    expect(response).to redirect_to(new_session_path)
    reader.update!(welcome_seen_at: nil)
    login(reader)
    get updates_path
    expect(response).to redirect_to(team_welcome_path(team))
  end

  it "別チームの記録、直接共有、退会した所属からの取得は404になる" do
    login(reader)
    other = join(Team.create!(name: "別チーム"))
    other_record = other.team.records.create!(title: "別件", opened_by_membership: other, origin: "consultation",
                                              status: "open")
    get team_record_consultation_updates_path(team, other_record)
    expect(response).to have_http_status(:not_found)
    record.update!(origin: "direct_share", status: "completed")
    get updates_path
    expect(response).to have_http_status(:not_found)
    reader.update!(left_at: Time.current)
    get updates_path
    expect(response).to have_http_status(:not_found)
  end

  def join(group)
    user = create(:user, email_verified_at: Time.current)
    group.memberships.create!(user: user, role: "member", joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end

  def publish(kind, member)
    RecordEntry.publish!(record: record, membership: member, kind: kind, body: "通知に載せない本文")
  end

  def login(member)
    post session_path, params: { email: member.user.email, password: member.user.password }
  end

  def updates_path
    team_record_consultation_updates_path(team, record)
  end
end
