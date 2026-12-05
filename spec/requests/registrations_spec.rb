require "rails_helper"

RSpec.describe "新規登録", type: :request do
  let(:attributes) do
    { display_name: "ユイ", email: "yui@example.com", password: "sample-passphrase" }
  end

  it "トップから表示名・メールアドレス・パスワードを入力するフォームを開ける" do
    get root_path
    link = Nokogiri::HTML(response.body).at_css("a[href='#{new_registration_path}']")
    expect(link).to be_present

    get link["href"]
    expect(response).to have_http_status(:ok)
    form = Nokogiri::HTML(response.body).at_css("form[action='#{registration_path}'][method='post']")
    expect(form).to be_present
    expect(form.css("input").map { |input| input["name"] }).to include(
      "user[display_name]", "user[email]", "user[password]"
    )
  end

  it "未認証の利用者を保存し、登録したブラウザにメールアドレスを案内する" do
    submitted = attributes.merge(email: "  Yui@Example.COM ", email_verified_at: Time.current.iso8601)
    expect do
      post registration_path, params: { user: submitted }
    end.to change(User, :count).by(1)

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(pending_registration_path)
    user = User.find_by!(email: "yui@example.com")
    expect(user.display_name).to eq("ユイ")
    expect(user.email_verified_at).to be_nil
    expect(user.password_digest).not_to eq(attributes[:password])
    expect(user.authenticate(attributes[:password])).to eq(user)

    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("確認メール", user.email)

    other_browser = open_session
    other_browser.get pending_registration_path
    expect(other_browser.response).to have_http_status(:redirect)
    expect(URI.parse(other_browser.response.location).path).to eq(new_registration_path)
  end

  it "表示名が空ならフォームに戻り、入力したメールアドレスは保持する" do
    expect do
      post registration_path, params: { user: attributes.merge(display_name: "  ") }
    end.not_to change(User, :count)

    expect(response.status).to eq(422)
    form = Nokogiri::HTML(response.body)
    expect(form.at_css("[role='alert']").text).to include("チーム内で表示する名前を入力してください。")
    expect(form.at_css("input[type=email]")["value"]).to eq(attributes[:email])
    expect(form.at_css("input[type=password]")["value"]).to be_blank
  end

  it "形式の違うメールアドレスと短いパスワードに日本語で修正を求める" do
    expect do
      post registration_path, params: { user: attributes.merge(email: "invalid", password: "short") }
    end.not_to change(User, :count)

    expect(response.status).to eq(422)
    errors = Nokogiri::HTML(response.body).at_css("[role='alert']").text
    expect(errors).to include("メールアドレスの形式を確認してください。", "15文字以上")
  end

  it "大文字・小文字や前後の空白だけが違うアドレスの再登録を受け付けない" do
    original = User.create!(attributes)
    duplicate = attributes.merge(display_name: "ミキ", email: "  YUI@example.com ")

    expect do
      post registration_path, params: { user: duplicate }
    end.not_to change(User, :count)

    expect(response.status).to eq(422)
    expect(original.reload.display_name).to eq("ユイ")
  end

  it "文字数が短くてもbcryptの上限72バイトを超えるパスワードは受け付けない" do
    expect do
      post registration_path, params: { user: attributes.merge(password: "あ" * 25) }
    end.not_to change(User, :count)
    expect(response.status).to eq(422)
  end
end
