require "rails_helper"

RSpec.describe "既存チームへの招待", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:team) { Team.create!(name: "北浜スタジオ") }
  let(:other_team) { Team.create!(name: "南浜スタジオ") }
  let(:owner) { create(:user, display_name: "ユイ", email_verified_at: Time.current) }
  let(:guest) { create(:user, display_name: "ミナ", email_verified_at: Time.current) }
  let!(:issuer) { add_membership(team, owner, "representative") }
  let(:issued) { TeamInvitation.issue!(issuer) }
  let(:invitation) { issued.first }
  let(:token) { issued.last }
  let(:acceptance) { { invitation_id: invitation.id, user_id: guest.id } }

  describe "代表者の招待管理" do
    it "自分が代表を務めるチームだけに入口を表示し、発行時に一度だけリンクを表示する" do
      host! "alternative.example.test"
      add_membership(other_team, owner, "member")
      sign_in(owner)
      follow_redirect!
      expect(page.at_css("a[href='#{team_invitations_path(team)}']")).to be_present
      expect(page.at_css("a[href='#{team_invitations_path(other_team)}']")).to be_nil

      expect { post team_invitations_path(team) }.to change(TeamInvitation, :count).by(1)
      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(team_invitations_path(team))
      follow_redirect!
      expect_protected_page(referrer: "same-origin")
      link = URI.parse(page.at_css("input#invitation-url")["value"])
      expect(link.host).to eq("example.com")
      expect(link.path).to eq(invitation_path)
      raw = Rack::Utils.parse_query(link.query).fetch("token")
      expect(TeamInvitation.locate(raw)).to eq(TeamInvitation.sole)

      get team_invitations_path(team)
      expect(response.body).not_to include(raw)
      expect(page.at_css("form[action='#{team_invitation_path(team, TeamInvitation.sole)}']")).to be_present
      delete team_invitation_path(team, TeamInvitation.sole)
      expect(response).to redirect_to(team_invitations_path(team))
      expect(TeamInvitation.locate(raw)).to be_nil
    end

    it "未ログイン・一般メンバー・退会済みの代表者には管理操作を許可しない" do
      expect_management_denied(:redirect)
      add_membership(team, guest, "member")
      sign_in(guest)
      expect_management_denied(:not_found)
      expect(TeamInvitation.locate(token)).to eq(invitation)
      delete session_path
      sign_in(owner)
      issuer.update!(left_at: Time.current)
      expect_management_denied(:not_found)
      expect(TeamInvitation.count).to eq(1)
    end

    it "別チームで代表を務めていても招待のIDを差し替えて取り消せない" do
      add_membership(other_team, guest, "representative")
      sign_in(guest)
      delete team_invitation_path(other_team, invitation)
      expect(response).to have_http_status(:not_found)
      expect(TeamInvitation.locate(token)).to eq(invitation)
    end
  end

  describe "招待を受けた人の参加確認" do
    it "参加待ちの本人が確認後に限り、招待先の一般メンバーとして歓迎画面に進める" do
      sign_in(guest)
      follow_redirect!
      expect(response.body).to include("ナレハブへようこそ！")
      get account_path(code: 1)
      expect(response.body).to include("チームへの参加待ち")
      open_invitation
      expect(response.body).to include(team.name, guest.display_name)
      expect(response.body).not_to include(token)
      expect(guest.memberships).to be_empty
      form = page.at_css("input[name='invitation_id']").ancestors("form").first
      expect(form["action"]).to eq(invitation_path)
      fields = form.css("input[type='hidden']").to_h do |input|
        [ input["name"], input["value"] ]
      end
      expect(fields).to include("invitation_id" => invitation.id.to_s, "user_id" => guest.id.to_s)

      post form["action"], params: fields.merge(team_id: other_team.id, role: "representative")
      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(team_welcome_path(team))
      expect(guest.memberships.reload.sole).to have_attributes(team:, role: "member", welcome_seen_at: nil)
      follow_redirect!
      expect(response.body).to include("ようこそ！", team.name)
      post team_welcome_path(team)
      expect(response).to redirect_to(team_records_path(team))
      get invitation_path(token:)
      expect_unavailable
    end

    it "未ログイン時はチーム名を伏せ、ログイン後も参加を確定せずに確認画面に戻る" do
      open_invitation
      expect(response.body).not_to include(team.name, token)
      expect(page.at_css("a[href='#{new_session_path}']")).to be_present
      expect(page.at_css("a[href='#{new_registration_path}']")).to be_present
      post invitation_path, params: acceptance
      expect(response).to redirect_to(new_session_path)
      sign_in(guest)
      expect(response).to redirect_to(invitation_path)
      follow_redirect!
      expect(response.body).to include(team.name, guest.display_name)
      expect(guest.memberships).to be_empty
    end

    it "新規登録・メール確認・ログインを経ても招待先を保持する" do
      open_invitation
      confirmation_token = nil
      allow(AccountMailer).to receive(:email_confirmation) do |_email, value|
        confirmation_token = value
        double(deliver_later: true)
      end
      attributes = attributes_for(:user)
      post registration_path, params: { user: attributes }
      expect(response).to redirect_to(pending_registration_path)
      post session_path, params: attributes.slice(:email, :password)
      expect(response.status).to eq(422)
      get email_confirmation_path(token: confirmation_token)
      expect(response).to redirect_to(new_session_path)
      post session_path, params: attributes.slice(:email, :password)
      expect(response).to redirect_to(invitation_path)
      follow_redirect!
      expect(response.body).to include(team.name, attributes.fetch(:display_name))
      expect(TeamInvitation.locate(token)).to eq(invitation)
    end

    it "既に所属している人には記録への入口を表示し、招待を消費しない" do
      add_membership(team, guest, "member")
      sign_in(guest)
      open_invitation
      expect(page.at_css("a[href='#{team_records_path(team)}']")).to be_present
      expect(page.at_css("input[name='invitation_id']")).to be_nil
      expect { post invitation_path, params: acceptance }.not_to change(Membership, :count)
      expect(TeamInvitation.locate(token)).to eq(invitation)
    end

    it "リンク未確認のまま、または別アカウントに切り替えて参加処理を送信できない" do
      sign_in(guest)
      post invitation_path, params: acceptance
      expect_unavailable
      open_invitation
      delete session_path
      another = create(:user, email_verified_at: Time.current)
      sign_in(another)
      expect(response).to redirect_to(account_path)
      open_invitation
      expect { post invitation_path, params: acceptance }.not_to change(Membership, :count)
      expect_unavailable
      expect(TeamInvitation.locate(token)).to eq(invitation)
    end

    it "別タブで違う招待を開いた場合、元の確認画面からどちらのチームにも参加できない" do
      sign_in(guest)
      other_issuer = add_membership(other_team, owner, "representative")
      other_link, other_token = TeamInvitation.issue!(other_issuer)
      open_invitation
      get invitation_path(token: other_token)
      expect(response).to redirect_to(invitation_path)
      post invitation_path, params: acceptance
      expect_unavailable
      expect(guest.memberships).to be_empty
      expect(TeamInvitation.available).to contain_exactly(invitation, other_link)
    end

    it "確認画面を開いた後で招待が取り消されたら参加できない" do
      sign_in(guest)
      open_invitation
      invitation.revoke!(issuer)
      expect { post invitation_path, params: acceptance }.not_to change(Membership, :count)
      expect_unavailable
    end

    it "発行から7日を過ぎると、確認済みの画面でも元のリンクでも参加できない" do
      sign_in(guest)
      open_invitation
      travel 7.days + 1.minute do
        post invitation_path, params: acceptance
        expect_unavailable
        get invitation_path(token:)
        expect_unavailable
      end
      expect(guest.memberships).to be_empty
    end

    it "参加を見送るとブラウザの確認状態だけを破棄し、元のリンクは使える" do
      sign_in(guest)
      open_invitation
      delete invitation_path
      expect(response).to redirect_to(account_path)
      post invitation_path, params: acceptance
      expect_unavailable
      open_invitation
      expect(response.body).to include(team.name)
      expect(guest.memberships).to be_empty
    end
  end

  def add_membership(target, user, role)
    target.memberships.create!(user:, role:, joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end

  def sign_in(user)
    post session_path, params: { email: user.email, password: user.password }
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def expect_management_denied(status)
    collection = team_invitations_path(team)
    { get: collection, post: collection, delete: team_invitation_path(team, invitation) }.each do |method, path|
      public_send(method, path)
      expect(response).to have_http_status(status)
    end
  end

  def open_invitation
    get invitation_path(token:)
    expect(response).to redirect_to(invitation_path)
    expect_protected_page
    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect_protected_page
  end

  def expect_protected_page(referrer: "no-referrer")
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(response.headers["Referrer-Policy"]).to eq(referrer)
  end

  def expect_unavailable
    expect(response).to have_http_status(:gone)
    expect(response.body).not_to include(team.name, other_team.name, token)
  end
end
