require "rails_helper"

RSpec.describe "本人宛てのチーム招待", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:team) { Team.create!(name: "北浜スタジオ") }
  let(:owner) { create(:user, display_name: "ユウキ", email_verified_at: Time.current) }
  let(:guest) { create(:user, display_name: "ミナ", email_verified_at: Time.current) }
  let(:other) { create(:user, display_name: "ミナ", email_verified_at: Time.current) }
  let!(:issuer) { add_representative(owner, team) }
  let(:code) { InvitationCode.issue!(guest) }
  let(:invite) { PersonalInvitation.issue!(issuer, code) }
  let(:acceptance) { accept_personal_invitation_path(invite) }

  before { allow(PersonalInvitationNotifier).to receive(:deliver).and_return(true) }

  it "招待用IDを本人だけに表示し、再発行は本人の操作に限る" do
    get account_path
    expect(response).to redirect_to(new_session_path)
    sign_in(guest)
    expect { get account_path }.not_to change(InvitationCode, :count)
    expect(response.body).to include("ナレハブへようこそ！")
    get account_path(code: 1)
    expect_private_page
    expect(response.body).to include(code.value, "IDをコピー", "LINEで送る", "QRコードを表示する")
    expect(response.body).not_to include("line.me", guest.email)
    post invitation_code_path, params: { kind: "id", user_id: other.id }
    expect(response).to have_http_status(:not_found)
    expect(InvitationCode.locate(code.value)).to eq(code)
    post invitation_code_path, params: { kind: "id", user_id: guest.id }
    expect(InvitationCode.locate(code.value)).to be_nil
  end

  it "対面用QRをPOSTで発行し、更新確認では値や名前を返さない" do
    sign_in(guest)
    expect { get account_path(qr: 1) }.not_to(change { InvitationCode.where(kind: "qr").count })
    post invitation_code_path, params: { kind: "qr", user_id: guest.id }
    expect(response).to redirect_to(account_path(qr: 1))
    follow_redirect!
    expect_private_page
    raw = page.at_css("[data-invitation-qr-code-value]")["data-invitation-qr-code-value"]
    expect(InvitationCode.locate(raw).user).to eq(guest)
    state = page.at_css("main")["data-invitation-refresh-state-value"]
    get state_account_path(qr: 1)
    expect(JSON.parse(response.body)).to eq("state" => state)
    expect(response.body).not_to include(guest.display_name, raw, guest.email)
    travel 11.minutes do
      get state_account_path(qr: 1)
      expect(JSON.parse(response.body)["state"]).not_to eq(state)
    end
  end

  it "招待だけを1回通知し、本人が参加を確定するまで記録を非公開にする" do
    sign_in(owner)
    fields = confirm(code)
    expect(response.body).to include(team.name, guest.display_name)
    expect(response.body).not_to include(code.value, guest.email)
    expect(PersonalInvitation.count).to eq(0)
    post team_personal_invitations_path(team), params: fields.merge(recipient_id: other.id)
    expect(response).to redirect_to(team_invitations_path(team))
    post team_personal_invitations_path(team), params: fields
    expect(PersonalInvitationNotifier).to have_received(:deliver).once
    invitation = PersonalInvitation.sole
    expect(invitation.recipient).to eq(guest)
    sign_in(guest)
    get team_records_path(team)
    expect(response).to have_http_status(:not_found)
    get account_path
    expect(response.body).to include("招待が届きました", team.name, owner.display_name)
    post accept_personal_invitation_path(invitation), params: { user_id: guest.id, role: "representative" }
    expect(response).to redirect_to(team_welcome_path(team))
    expect(guest.memberships.sole).to have_attributes(team:, role: "member")
  end

  it "一般メンバーや退会済みの代表者には照合も送信も許可しない" do
    sign_in(owner)
    fields = confirm(code)
    issuer.update!(role: "member")
    post preview_team_personal_invitations_path(team), params: { membership_id: issuer.id, invite_code: code.value }
    expect(response).to have_http_status(:not_found)
    issuer.update!(role: "representative", left_at: Time.current)
    post team_personal_invitations_path(team), params: fields
    expect(response).to have_http_status(:not_found)
    expect(PersonalInvitation.count).to eq(0)
  end

  it "別チーム・別代表者へのすり替えと署名改変を拒否する" do
    sign_in(owner)
    fields = confirm(code)
    another = add_representative(owner, Team.create!(name: "南浜スタジオ"))
    post team_personal_invitations_path(another.team), params: fields.merge(membership_id: another.id)
    post team_personal_invitations_path(team), params: fields.merge(confirmation: "broken")
    second = add_representative(other, team)
    sign_in(other)
    post team_personal_invitations_path(team), params: fields.merge(membership_id: second.id)
    expect(PersonalInvitation.count).to eq(0)
    expect(PersonalInvitationNotifier).not_to have_received(:deliver)
  end

  it "再発行前の確認画面や時間の経った画面から招待を送れない" do
    sign_in(owner)
    fields = confirm(code)
    fresh = InvitationCode.issue!(guest, regenerate: true)
    post team_personal_invitations_path(team), params: fields
    recent = confirm(fresh)
    travel(11.minutes) { post team_personal_invitations_path(team), params: recent }
    expect(PersonalInvitation.count).to eq(0)
  end

  it "QRでの招待はメールの予約が失敗してもアプリから受け取れる" do
    allow(PersonalInvitationNotifier).to receive(:deliver).and_return(false)
    sign_in(owner)
    fields = confirm(InvitationCode.issue!(guest, kind: "qr"))
    post team_personal_invitations_path(team), params: fields
    follow_redirect!
    expect(response.body).to include("メール通知はできなかった", guest.display_name)
    sign_in(guest)
    get account_path
    expect(response.body).to include("このチームに参加する")
  end

  it "同名の別人やアカウントを切り替えたタブから受諾も辞退もできない" do
    invite
    sign_in(other)
    get account_path
    expect(response.body).not_to include(team.name)
    post acceptance, params: { user_id: other.id }
    expect(response).to have_http_status(:not_found)
    delete personal_invitation_path(invite), params: { user_id: other.id }
    expect(response).to have_http_status(:not_found)
    sign_in(guest)
    post acceptance, params: { user_id: other.id }
    expect(response).to have_http_status(:not_found)
    expect(PersonalInvitation.available).to include(invite)
  end

  it "取り消すと状態が変わり、古いページの参加ボタンは使えない" do
    invite
    sign_in(guest)
    get account_path
    state = page.at_css("main")["data-invitation-refresh-state-value"]
    sign_in(owner)
    delete team_personal_invitation_path(team, invite), params: { membership_id: issuer.id }
    expect(response).to redirect_to(team_invitations_path(team))
    sign_in(guest)
    get state_account_path
    expect(JSON.parse(response.body)["state"]).not_to eq(state)
    post acceptance, params: { user_id: guest.id }
    expect(guest.memberships).to be_empty
  end

  it "参加を見送った後は招待を再利用できない" do
    sign_in(guest)
    delete personal_invitation_path(invite), params: { user_id: guest.id }
    expect(invite.reload.declined_at).to be_present
    post acceptance, params: { user_id: guest.id }
    expect(guest.memberships).to be_empty
  end

  def sign_in(user)
    delete session_path
    post session_path, params: { email: user.email, password: user.password }
    expect(response).to redirect_to(account_path)
  end

  def add_representative(user, team)
    Membership.create!(team:, user:, role: "representative", joined_at: 1.day.ago)
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def expect_private_page
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(response.headers["Referrer-Policy"]).to eq("same-origin")
  end

  def confirm(record)
    post preview_team_personal_invitations_path(team), params: { invite_code: record.value, membership_id: issuer.id }
    expect(response).to have_http_status(:ok)
    expect_private_page
    confirmation_fields
  end

  def confirmation_fields
    form = page.at_css("form[action='#{team_personal_invitations_path(team)}']")
    form.css("input[type='hidden']").to_h { |input| [ input["name"], input["value"] ] }
  end
end
