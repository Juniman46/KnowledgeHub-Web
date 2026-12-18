require "rails_helper"

RSpec.describe "メール認証とパスワード再設定", type: :request do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  let(:email) { "yui@example.test" }
  let(:password) { "original-passphrase" }
  let(:new_password) { "replacement-passphrase" }
  let(:registration) { { display_name: "ユイ", email: email, password: password } }
  let(:verified_user) { User.create!(**registration, email_verified_at: Time.current) }

  before { ActionMailer::Base.deliveries.clear }
  after { ActionMailer::Base.deliveries.clear }

  def email_link
    mail = ActionMailer::Base.deliveries.last
    html = mail.html_part || (mail if mail.mime_type == "text/html")
    return URI.parse(html_link(html)) if html

    text = (mail.text_part || mail).body.decoded
    URI.parse(URI.extract(text, %w[http https]).fetch(0))
  end

  def html_link(mail)
    Nokogiri::HTML(mail.body.decoded).at_css("a[href]")["href"]
  end

  def register
    perform_enqueued_jobs { post registration_path, params: { user: registration } }
  end

  def request_reset(address)
    perform_enqueued_jobs { post password_reset_path, params: { email: address } }
  end

  def reset_params(link)
    { token: Rack::Utils.parse_query(link.query).fetch("token"),
      password: new_password, password_confirmation: new_password }
  end

  describe "メール認証" do
    it "確認済みのリンクをもう一度開いても認証日時は変えずログインを案内する" do
      register
      link = email_link
      get link.request_uri
      user = User.find_by!(email:)
      confirmed_at = user.email_verified_at
      travel 1.minute do
        get link.request_uri
        expect(response).to redirect_to(new_session_path)
        expect(response.headers["Referrer-Policy"]).to eq("no-referrer")
        follow_redirect!
        expect(response.body).to include("メールアドレスは確認済みです。ログインしてください。")
        expect(response.body).not_to include("再送してください", link.query)
        expect(user.reload.email_verified_at).to eq(confirmed_at)
        expect(user.login_sessions).to be_empty
      end
    end

    it "認証後も古い宛先のリンク・別用途・不正な値・期限切れで確認済みとは案内しない" do
      register
      old_link = email_link
      perform_enqueued_jobs do
        patch correct_email_registration_path, params: { user: { email: "new@example.test" } }
      end
      latest = email_link
      get latest.request_uri
      _, reset = User.password_reset_delivery("new@example.test")
      expect_invalid_confirmation(old_link.request_uri)
      expect_invalid_confirmation(email_confirmation_path(token: reset))
      expect_invalid_confirmation(email_confirmation_path(token: "invalid"))
      expect(AuthToken.locate(:password_reset, reset)).to be_present
      travel(25.hours) { expect_invalid_confirmation(latest.request_uri) }
    end

    it "別人でログイン中の端末では認証してもアカウントを切り替えず、元のブラウザでのログインを案内する" do
      other = create(:user, email_verified_at: Time.current)
      browser = open_session
      browser.post session_path, params: { email: other.email, password: other.password }
      register
      browser.get email_link.request_uri
      browser.follow_redirect!
      expect(browser.response.body).to include(other.display_name, "別のアカウントでログイン中です")
      expect(browser.response.body).not_to include(email)
      get pending_registration_path
      expect(response).to redirect_to(new_session_path)
      follow_redirect!
      expect(response.body).to include("メールアドレスは確認済みです")
    end

    it "登録したメールに確認リンクを送り、認証前のログインを拒否する" do
      expect { register }.to change(ActionMailer::Base.deliveries, :size).by(1)
      expect(response).to redirect_to(pending_registration_path)
      expect(ActionMailer::Base.deliveries.last.to).to eq([ email ])

      post session_path, params: { email: email, password: password }
      expect(response).to have_http_status(:unprocessable_content)
      expect(LoginSession.count).to eq(0)

      other_browser = open_session
      other_browser.get email_link.request_uri
      expect(other_browser.response).to have_http_status(:see_other)
      expect(URI.parse(other_browser.response.location).path).to eq(new_session_path)
      expect(User.find_by!(email: email).email_verified_at).to be_present

      other_browser.post session_path, params: { email: email, password: password }
      expect(URI.parse(other_browser.response.location).path).to eq(account_path)
    end

    it "入力したアドレスを訂正して確認メールを再送し、最新のリンクだけで認証できる" do
      register
      old_link = email_link
      corrected_address = "yui-corrected@example.test"
      follow_redirect!
      expect(Nokogiri::HTML(response.body).at_css("form[action='#{correct_email_registration_path}']")).to be_present

      expect do
        perform_enqueued_jobs do
          patch correct_email_registration_path, params: { user: { email: corrected_address } }
        end
      end.to change(ActionMailer::Base.deliveries, :size).by(1)
      expect(response).to redirect_to(pending_registration_path)
      expect(ActionMailer::Base.deliveries.last.to).to eq([ corrected_address ])
      expect(User.find_by(email: email)).to be_nil

      get old_link.request_uri
      user = User.find_by!(email: corrected_address)
      expect(user.email_verified_at).to be_nil

      get email_link.request_uri
      expect(response).to redirect_to(new_session_path)
      expect(user.reload.email_verified_at).to be_present
      post session_path, params: { email: corrected_address, password: password }
      expect(response).to redirect_to(account_path)
    end

    it "認証後は元の登録ブラウザからでもメールアドレスを変更できない" do
      register
      open_session.get email_link.request_uri

      expect do
        perform_enqueued_jobs do
          patch correct_email_registration_path, params: { user: { email: "other@example.test" } }
        end
      end.not_to change(ActionMailer::Base.deliveries, :size)
      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(new_session_path)
      expect(User.find_by!(email: email).email_verified_at).to be_present
    end

    it "登録したブラウザの情報がない場合はアドレスを訂正できない" do
      register
      other_browser = open_session

      expect do
        perform_enqueued_jobs do
          other_browser.patch correct_email_registration_path, params: { user: { email: "other@example.test" } }
        end
      end.not_to change(ActionMailer::Base.deliveries, :size)
      expect(User.find_by!(email: email).email_verified_at).to be_nil
    end

    it "期限を過ぎたリンクで認証できない" do
      register
      link = email_link

      travel 25.hours do
        get link.request_uri
        expect(response).to redirect_to(new_session_path)
        expect(User.find_by!(email: email).email_verified_at).to be_nil
      end
    end
  end

  def expect_invalid_confirmation(url)
    get url
    expect(response).to redirect_to(new_session_path)
    follow_redirect!
    expect(response.body).to include("この確認リンクは使えません")
    expect(response.body).not_to include("確認済みです")
  end

  describe "招待から登録した人の初回ログイン" do
    let(:team) { Team.create!(name: "海辺スタジオ") }
    let(:owner) { create(:user, email_verified_at: Time.current) }
    let(:issuer) { team.memberships.create!(user: owner, role: "representative", joined_at: Time.current) }
    let(:issued) { TeamInvitation.issue!(issuer) }
    let(:invitation) { issued.first }
    let(:token) { issued.last }
    let(:user) { User.find_by!(email:) }
    let(:browser) { open_session }

    it "別のブラウザでメールを確認し、本人が参加を決めるまで招待を消費せず、歓迎画面から記録へ進む" do
      register_from_invitation
      expect(response.body).to include("別の端末", "確認が済んだ方はログイン")
      expect(response.body).not_to include(token)
      expect(email_link.query).not_to include(token)
      browser.get email_link.request_uri
      browser.post session_path, params: { email:, password: }
      expect(URI.parse(browser.response.location).path).to eq(invitation_path)
      browser.follow_redirect!
      expect(browser.response.body).to include(team.name, user.display_name, "このチームに参加する")
      expect(user.reload.registration_invitation_id).to be_nil
      expect(user.memberships).to be_empty
      expect(TeamInvitation.locate(token)).to eq(invitation)
      browser.post invitation_path, params: { invitation_id: invitation.id, user_id: user.id }
      browser.follow_redirect!
      expect(browser.response.body).to include("ようこそ！", team.name)
      expect(user.memberships.reload.sole).to have_attributes(team:, role: "member")
      browser.post team_welcome_path(team)
      expect(URI.parse(browser.response.location).path).to eq(team_records_path(team))
      expect(TeamInvitation.locate(token)).to be_nil
    end

    it "未認証時やパスワード誤りでは招待を保持し、参加を見送った後のログインでは復元しない" do
      register_from_invitation
      browser.post session_path, params: { email:, password: }
      expect(browser.response.status).to eq(422)
      open_session.get email_link.request_uri
      browser.post session_path, params: { email:, password: "wrong" }
      expect(browser.response.status).to eq(422)
      expect(user.reload.registration_invitation).to eq(invitation)
      browser.post session_path, params: { email:, password: }
      expect(URI.parse(browser.response.location).path).to eq(invitation_path)
      browser.delete invitation_path
      post session_path, params: { email:, password: }
      expect(response).to redirect_to(account_path)
      expect(TeamInvitation.locate(token)).to eq(invitation)
    end

    it "登録ブラウザでも認証ブラウザでも別人には招待情報を渡さない" do
      register_from_invitation
      browser.get email_link.request_uri
      credentials = { email: owner.email, password: owner.password }
      post session_path, params: credentials
      expect(response).to redirect_to(account_path)
      browser.post session_path, params: credentials
      expect(URI.parse(browser.response.location).path).to eq(account_path)
      expect(user.reload.registration_invitation).to eq(invitation)
    end

    it "招待IDを登録フォームに追加しても保存しない" do
      post registration_path, params: { user: registration.merge(registration_invitation_id: invitation.id) }
      expect(user.registration_invitation_id).to be_nil
    end

    it "登録後に無効になった招待でチーム名を表示せず参加させない" do
      register_from_invitation
      browser.get email_link.request_uri
      invitation.revoke!(issuer)
      browser.post session_path, params: { email:, password: }
      browser.follow_redirect!
      expect(browser.response).to have_http_status(:gone)
      expect(browser.response.body).not_to include(team.name)
      expect(user.reload.registration_invitation_id).to be_nil
      expect(user.memberships).to be_empty
    end

    it "ログイン直前に本人が別の招待を開いた場合はそちらを優先する" do
      register_from_invitation
      browser.get email_link.request_uri
      other = Team.create!(name: "山のスタジオ")
      representative = other.memberships.create!(user: owner, role: "representative", joined_at: Time.current)
      _, other_token = TeamInvitation.issue!(representative)
      browser.get invitation_path(token: other_token)
      browser.post session_path, params: { email:, password: }
      browser.follow_redirect!
      expect(browser.response.body).to include(other.name)
      expect(browser.response.body).not_to include(team.name)
      expect(user.reload.registration_invitation_id).to be_nil
    end

    it "ログインする端末に取り消し済みの招待が残っていても登録時の有効な招待先に戻る" do
      stale, raw = TeamInvitation.issue!(issuer)
      browser.get invitation_path(token: raw)
      stale.revoke!(issuer)
      register_from_invitation
      browser.get email_link.request_uri
      browser.post session_path, params: { email:, password: }
      browser.follow_redirect!
      expect(browser.response).to have_http_status(:ok)
      expect(browser.response.body).to include(team.name, "このチームに参加する")
      expect(user.memberships).to be_empty
    end

    def register_from_invitation
      get invitation_path(token:)
      follow_redirect!
      register
      follow_redirect!
      expect(user.registration_invitation).to eq(invitation)
    end
  end

  describe "パスワード再設定" do
    it "メールのリンクで再設定し、新しいパスワードだけでログインできる" do
      get new_session_path
      link = Nokogiri::HTML(response.body).at_css("a[href='#{new_password_reset_path}']")
      expect(link).to be_present
      get link["href"]
      expect(response).to have_http_status(:ok)

      expect { request_reset(verified_user.email) }.to change(ActionMailer::Base.deliveries, :size).by(1)
      expect(response).to redirect_to(new_session_path)
      expect(ActionMailer::Base.deliveries.last.to).to eq([ email ])
      reset_link = email_link

      get reset_link.request_uri
      expect(response).to have_http_status(:ok)
      expect(Nokogiri::HTML(response.body).at_css("form[action='#{password_reset_path}']")).to be_present
      patch password_reset_path, params: reset_params(reset_link)
      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(new_session_path)

      post session_path, params: { email: email, password: password }
      expect(response).to have_http_status(:unprocessable_content)
      post session_path, params: { email: email, password: new_password }
      expect(response).to redirect_to(account_path)
    end

    it "再設定後はリンクの再利用と既存セッションを無効にする" do
      other_browser = open_session
      other_browser.post session_path, params: { email: verified_user.email, password: password }
      expect(URI.parse(other_browser.response.location).path).to eq(account_path)

      request_reset(email)
      link = email_link
      patch password_reset_path, params: reset_params(link)
      expect(response).to redirect_to(new_session_path)

      other_browser.get account_path
      expect(URI.parse(other_browser.response.location).path).to eq(new_session_path)

      get link.request_uri
      expect(response).to redirect_to(new_password_reset_path)
      patch password_reset_path, params: reset_params(link).merge(
        password: "replay-passphrase", password_confirmation: "replay-passphrase"
      )
      expect(response).to redirect_to(new_password_reset_path)
      expect(verified_user.reload.authenticate(new_password)).to eq(verified_user)
    end

    it "登録の有無にかかわらず同じ案内になり、未登録のアドレスには送信しない" do
      request_reset(verified_user.email)
      follow_redirect!
      message = Nokogiri::HTML(response.body).at_css("[role='status'], [role='alert']")&.text
      expect(message).to be_present

      expect { request_reset("unknown@example.test") }.not_to change(ActionMailer::Base.deliveries, :size)
      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(new_session_path)
      follow_redirect!
      expect(response.body).to include(message.strip)
    end

    it "入力したパスワードと確認欄が違えば、変更せずに入力を促す" do
      request_reset(verified_user.email)
      link = email_link
      patch password_reset_path, params: reset_params(link).merge(password_confirmation: "mismatched-passphrase")

      expect(response).to have_http_status(:unprocessable_content)
      expect(verified_user.reload.authenticate(password)).to eq(verified_user)
    end

    it "期限を過ぎた再設定リンクでパスワードを変更できない" do
      request_reset(verified_user.email)
      link = email_link

      travel 31.minutes do
        get link.request_uri
        expect(response).to redirect_to(new_password_reset_path)
        patch password_reset_path, params: reset_params(link)
        expect(response).to redirect_to(new_password_reset_path)
        expect(verified_user.reload.authenticate(password)).to eq(verified_user)
      end
    end

    it "未認証の利用者がパスワードを変更してもメール認証は完了しない" do
      unverified_user = User.create!(registration)
      request_reset(unverified_user.email)
      patch password_reset_path, params: reset_params(email_link)

      expect(response).to redirect_to(new_session_path)
      expect(unverified_user.reload.email_verified_at).to be_nil
      expect(unverified_user.authenticate(new_password)).to eq(unverified_user)
      post session_path, params: { email: email, password: new_password }
      expect(response).to have_http_status(:unprocessable_content)
    end
  end
end
