require "rails_helper"

RSpec.describe "個人アカウントでのログイン", type: :request do
  let(:password) { "yui-sample-passphrase" }
  let(:yui) do
    User.create!(display_name: "ユイ", email: "yui@example.com", password: password, email_verified_at: Time.current)
  end

  let(:miki_password) { "miki-sample-passphrase" }
  let(:miki) do
    User.create!(display_name: "ミキ", email: "miki@example.com", password: miki_password,
                 email_verified_at: Time.current)
  end
  let(:shared_team) do
    team = Team.create!(name: "北浜スタジオ")
    team.memberships.create!(user: yui, role: "representative", joined_at: Time.current)
    team.memberships.create!(user: miki, role: "member", joined_at: Time.current)
    team
  end

  it "トップからメールアドレスとパスワードを入力するログイン画面へ進める" do
    get root_path
    link = Nokogiri::HTML(response.body).at_css("a[href='#{new_session_path}']")
    expect(link).to be_present

    get link["href"]
    expect(response).to have_http_status(:ok)
    form = Nokogiri::HTML(response.body).at_css("form[action='#{session_path}'][method='post']")
    expect(form).to be_present
    expect(form.at_css("input[type=email][name=email]")).to be_present
    expect(form.at_css("input[type=password][name=password]")).to be_present
  end

  it "同じチームの認証済みの2人が個別にログインし、一方のログアウト後も他方を識別できる" do
    team = shared_team

    post session_path, params: { email: " #{yui.email.upcase} ", password: password }
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(account_path)
    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(yui.display_name, team.name)
    expect(response.body).not_to include(miki.display_name)

    miki_browser = open_session
    miki_browser.post session_path, params: { email: miki.email, password: miki_password }
    expect(miki_browser.response).to have_http_status(:see_other)
    miki_browser.follow_redirect!
    expect(miki_browser.response).to have_http_status(:ok)
    expect(miki_browser.response.body).to include(miki.display_name, team.name)
    expect(miki_browser.response.body).not_to include(yui.display_name)

    get account_path
    expect(response.body).to include(yui.display_name)
    expect { delete session_path }.to change { yui.login_sessions.count }.from(1).to(0)
    expect(miki.login_sessions.count).to eq(1)
    get account_path
    expect(response).to redirect_to(new_session_path)

    miki_browser.get account_path
    expect(miki_browser.response).to have_http_status(:ok)
    expect(miki_browser.response.body).to include(miki.display_name)
  end

  it "同じ利用者が2台でログインしたときも、ログアウトした端末のセッションだけを失効させる" do
    credentials = { email: yui.email, password: password }
    post session_path, params: credentials
    other_device = open_session
    other_device.post session_path, params: credentials

    expect { delete session_path }.to change { yui.login_sessions.count }.from(2).to(1)
    get account_path
    expect(response).to redirect_to(new_session_path)
    other_device.get account_path
    expect(other_device.response).to have_http_status(:ok)
    expect(other_device.response.body).to include(yui.display_name)
  end

  it "有効な所属がなくなった利用者には開始方法の選択を表示し、退会したチーム名は表示しない" do
    former_team = Team.create!(name: "退会済みスタジオ")
    former_team.memberships.create!(user: yui, role: "member", joined_at: 1.week.ago, left_at: 1.day.ago)

    post session_path, params: { email: yui.email, password: password }
    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(yui.display_name, "ナレハブへようこそ！")
    expect(response.body).not_to include(former_team.name)
  end

  it "入力不足・不正な形式・未登録・パスワード誤り・未認証に同じエラーを返す" do
    pending_user = User.create!(display_name: "ケン", email: "ken@example.com", password: password)
    attempts = [
      { email: "", password: "" },
      { email: yui.email, password: "" },
      { email: "invalid", password: password },
      { email: "unknown@example.com", password: password },
      { email: yui.email, password: "wrong-passphrase" },
      { email: pending_user.email, password: password }
    ]

    messages = attempts.map do |credentials|
      post session_path, params: credentials
      expect(response.status).to eq(422)
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("input[type=password]")["value"]).to be_blank
      message = page.at_css("[role='alert']")&.text
      expect(message).to be_present

      get account_path
      expect(response).to redirect_to(new_session_path)
      message
    end

    expect(messages.uniq.size).to eq(1)
  end
end
