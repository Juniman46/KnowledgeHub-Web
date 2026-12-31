require "rails_helper"

RSpec.describe "通常チームの作成", type: :request do
  let(:actor) { create(:user, email_verified_at: Time.current) }
  let(:other) { create(:user, email_verified_at: Time.current) }
  let(:team) { Team.create!(name: "同じ名前のスタジオ") }

  it "確認済みでログイン中の本人にだけフォームを開く" do
    get new_team_path
    expect(response).to redirect_to(new_session_path)
    expect { submit }.not_to change(Team, :count)
    actor.update!(email_verified_at: nil)
    sign_in(actor)
    get new_team_path
    expect(response).to redirect_to(new_session_path)
    expect { submit }.not_to change(Team, :count)
  end

  it "GETでは作成せず、POSTで同名のチームから独立したチームと代表者を作る" do
    team
    sign_in(actor)
    expect { get new_team_path }.not_to change(Team, :count)
    expect(response.body).to include("作成すると、あなたが最初の代表者になります。")
    expect(response.headers["Referrer-Policy"]).to eq("same-origin")
    expect do
      submit("　同じ名前のスタジオ  ", team_id: team.id, role: "member", user_id: other.id)
    end.to change(Team, :count).by(1)
    membership = actor.memberships.sole
    expect(membership).to have_attributes(role: "representative", left_at: nil, welcome_seen_at: nil)
    expect(membership.joined_at).to be_present
    expect(membership.team.name).to eq(team.name)
    expect(membership.team).not_to eq(team)
    expect(other.memberships).to be_empty
    expect(team.memberships).to be_empty
    expect(response).to redirect_to(team_welcome_path(membership.team))
    follow_redirect!
    expect(response.body).to include("あなたが代表者です。", team_invitations_path(membership.team))
    post team_welcome_path(membership.team)
    expect(response).to redirect_to(team_records_path(membership.team))
    expect { submit }.not_to change(Team, :count)
    expect(response).to redirect_to(account_path)
  end

  it "空白の入力に日本語のエラーを返し、作成しない" do
    sign_in(actor)
    expect { submit("　 \t") }.not_to change(Team, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("チーム名を入力してください。")
  end

  it "所属の保存が失敗した時にチームを取り消し、入力を維持する" do
    sign_in(actor)
    allow_any_instance_of(Membership).to receive(:save!).and_raise(ActiveRecord::RecordInvalid.new(Membership.new))
    expect { submit("入力済みの名前") }.not_to change(Team, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("チームを作成できませんでした。", 'value="入力済みの名前"')
    expect(actor.memberships).to be_empty
  end

  it "フォーム表示後に参加済みや招待到着となったら作成せず、最後の招待を見送ると選択へ戻る" do
    sign_in(actor)
    get new_team_path
    expect(response).to have_http_status(:ok)
    issuer = team.memberships.create!(user: other, role: "representative", joined_at: Time.current)
    invitation = PersonalInvitation.issue!(issuer, InvitationCode.issue!(actor))
    expect { submit }.not_to change(Team, :count)
    follow_redirect!
    expect(response.body).to include("招待が届きました")
    get new_team_path
    expect(response).to redirect_to(account_path)
    delete personal_invitation_path(invitation), params: { user_id: actor.id }
    follow_redirect!
    expect(response.body).to include("ナレハブへようこそ！", "参加を見送りました。")

    get new_team_path
    team.memberships.create!(user: actor, role: "member", joined_at: Time.current)
    expect { submit }.not_to change(Team, :count)
    expect(response).to redirect_to(account_path)
  end

  it "別タブで招待リンクを開いた後は参加確認を優先し、キャンセル後は選択に戻る" do
    issuer = team.memberships.create!(user: other, role: "representative", joined_at: Time.current)
    _invitation, token = TeamInvitation.issue!(issuer)
    sign_in(actor)
    get invitation_path(token:)
    expect(response).to redirect_to(invitation_path)
    get account_path
    expect(response).to redirect_to(invitation_path)
    expect { submit }.not_to change(Team, :count)
    expect(response).to redirect_to(invitation_path)
    delete invitation_path
    follow_redirect!
    expect(response.body).to include("ナレハブへようこそ！")
  end

  it "失効した招待は作成を妨げない" do
    issuer = team.memberships.create!(user: other, role: "representative", joined_at: Time.current)
    invitation = PersonalInvitation.issue!(issuer, InvitationCode.issue!(actor))
    invitation.update!(expires_at: 1.minute.ago)
    sign_in(actor)
    expect { submit }.to change(Team, :count).by(1)
  end

  it "別の利用者でログインし直した古いタブのPOSTを受け付けない" do
    sign_in(actor)
    get new_team_path
    delete session_path
    sign_in(other)
    expect { submit }.not_to change(Team, :count)
    expect(response).to have_http_status(:not_found)
  end

  def sign_in(user)
    post session_path, params: { email: user.email, password: user.password }
  end

  def submit(name = "新しいチーム", **attributes)
    post teams_path, params: { user_id: actor.id, team: attributes.merge(name:) }
  end
end
