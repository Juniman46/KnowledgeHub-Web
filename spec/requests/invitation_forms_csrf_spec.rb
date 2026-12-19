require "rails_helper"

RSpec.describe "招待フォームの送信元とCSRF保護", type: :request do
  let(:guest) { create(:user, email_verified_at: Time.current) }
  let(:owner) { create(:user, email_verified_at: Time.current) }
  let(:team) { Team.create!(name: "招待の確認用チーム") }

  around do |example|
    protection = ApplicationController.allow_forgery_protection
    per_form = ApplicationController.per_form_csrf_tokens
    origin_check = ApplicationController.forgery_protection_origin_check
    ApplicationController.allow_forgery_protection = true
    ApplicationController.per_form_csrf_tokens = true
    ApplicationController.forgery_protection_origin_check = true
    example.run
  ensure
    ApplicationController.allow_forgery_protection = protection
    ApplicationController.per_form_csrf_tokens = per_form
    ApplicationController.forgery_protection_origin_check = origin_check
  end

  it "アカウントを再読み込みしてからQRを発行できる" do
    login(guest)
    get account_path(code: 1)
    expect_form_policy
    submit(qr_form)

    expect(response).to redirect_to(account_path(qr: 1))
    follow_redirect!
    expect(page.at_css("[data-invitation-qr-code-value]")).to be_present
  end

  it "代表者がIDを照合しても、確認操作までは招待を送らない" do
    team.memberships.create!(user: owner, role: "representative", joined_at: Time.current)
    login(owner)
    get team_invitations_path(team)
    expect_form_policy
    form = page.at_css("form[action='#{preview_team_personal_invitations_path(team)}']")
    submit(form, extra: { invite_code: InvitationCode.issue!(guest).value })

    expect(response).to have_http_status(:ok)
    expect(page.at_css("h1").text).to eq("招待内容の確認")
    expect(PersonalInvitation.count).to eq(0)
  end

  it "送信元がnullのときやトークンが不正なときはQRを発行しない" do
    login(guest)
    get account_path(code: 1)
    form = qr_form
    submit(form, origin: "null")
    expect(response).to have_http_status(:unprocessable_content)
    submit(form, extra: { authenticity_token: "invalid" })
    expect(response).to have_http_status(:unprocessable_content)
    expect(InvitationCode.where(user: guest, kind: "qr")).to be_empty
  end

  it "新規チームの作成フォームでは同一オリジンと正しいトークンを要求する" do
    login(guest)
    get new_team_path
    expect_form_policy
    form = page.at_css("form[action='#{teams_path}']")
    fields = { team: { name: "検証用スタジオ" } }
    expect { submit(form, origin: "null", extra: fields) }.not_to change(Team, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect { submit(form, extra: fields) }.to change(Team, :count).by(1)
  end

  it "本人専用の体験チームを作るPOSTも同一オリジンとトークンを確認する" do
    %w[設備・備品 お客様対応].each { |name| Category.find_or_create_by!(team_id: nil, name: name) }
    login(guest)
    expect_form_policy
    form = page.at_css("form[action='#{personal_trial_path}']")
    expect { submit(form, origin: "null") }.not_to change(Team, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect { submit(form, extra: { authenticity_token: "invalid" }) }.not_to change(Team, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect { submit(form) }.to change(Team, :count).by(1)
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def login(user)
    get new_session_path
    submit(page.at_css("form[action='#{session_path}']"), extra: { email: user.email, password: user.password })
    expect(response).to redirect_to(account_path)
    follow_redirect!
  end

  def qr_form
    page.at_css("input[name='kind'][value='qr']").ancestors("form").first
  end

  def expect_form_policy
    expect(response.headers["Referrer-Policy"]).to eq("same-origin")
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(page.at_css("meta[name='referrer'][content='same-origin']")).to be_present
  end

  def submit(form, origin: request.base_url, extra: {})
    fields = form.css("input[type='hidden']").to_h { |node| [ node["name"], node["value"] ] }
    expect(fields["authenticity_token"]).to be_present
    post form["action"], params: fields.merge(extra.stringify_keys), headers: { "Origin" => origin }
  end
end
