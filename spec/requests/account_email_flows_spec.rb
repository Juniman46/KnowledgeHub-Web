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
