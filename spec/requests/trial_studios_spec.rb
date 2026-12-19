require "rails_helper"

RSpec.describe "お試しスタジオ", type: :request do
  let(:user) { create(:user, email_verified_at: Time.current) }
  let(:team) { Team.create!(name: "招待されたスタジオ") }
  let(:member) { team.memberships.create!(user: user, role: "member", joined_at: 1.day.ago) }

  def sign_in
    post session_path, params: { email: user.email, password: user.password }
  end

  def page
    Nokogiri::HTML(response.body)
  end

  it "ログインと有効な所属が必要で、参加待ちや退会済みの場合は表示しない" do
    get trial_studio_path
    expect(response).to redirect_to(new_session_path)
    sign_in
    get account_path
    expect(page.at_css(".trial-window")).to be_nil
    get trial_studio_path
    expect(response).to have_http_status(:not_found)
    member.update!(left_at: Time.current)
    get trial_studio_path
    expect(response).to have_http_status(:not_found)
  end

  it "ようこそ画面から8件を読んでも初回確認、チームの記録と集計には触れない" do
    member
    sign_in
    get team_welcome_path(team)
    expect(page.at_css(".trial-glimpse")["type"]).to eq("button")
    expect(page.at_css("form#trial-team-welcome")["action"]).to eq(team_welcome_path(team))
    expect { get trial_studio_path }.not_to(change do
      [ Record.count, HelpfulReaction.count, member.reload.welcome_seen_at ]
    end)
    expect(response).to have_http_status(:ok)
    expect(response.headers.fetch("Cache-Control")).to include("no-store")
    expect(page.css(".trial-card").size).to eq(8)
    expect(page.css(".trial-detail").size).to eq(8)
    expect(page.css(".trial-detail [data-trial-photo]").size).to eq(2)
    expect(page.at_css('.trial-detail[data-id="rings"]').text).to include("青いテープの2個は隣のクラス専用です")
    expect(page.css("form, a, button:not([type='button'])")).to be_empty
    expect(response.body).not_to include(team.name)
  end

  it "空なら大きく案内し、投稿後は絞り込んでもフッターだけに残す" do
    member.update!(welcome_seen_at: Time.current)
    sign_in
    get team_records_path(team)
    expect(page.at_css(".trial-empty .trial-window")).to be_present
    expect(response.body).not_to include("誰や〜！笑")
    create_share
    [ {}, { q: "該当しない" } ].each do |filters|
      get team_records_path(team), params: filters
      expect(page.css(".trial-window").size).to eq(1)
      expect(page.at_css(".records-back ~ div .trial-hint").text).to include("初めての方")
      expect(page.at_css(".trial-empty")).to be_nil
    end
    get trial_studio_path
    expect(response.body).not_to include("実チーム限定の投稿")
  end

  it "投稿フォームの外から開け、記録一覧とアカウントに例の本文を埋め込まない" do
    member.update!(welcome_seen_at: Time.current)
    sign_in
    [ account_path, ask_team_records_path(team), share_team_records_path(team) ].each do |path|
      get path
      expect(page.css(".trial-window").size).to eq(1)
      expect(page.at_css("form .trial-window")).to be_nil
      expect(response.body).not_to include("誰や〜！笑")
    end
  end

  def create_share
    category = Category.find_or_create_by!(name: "設備・備品")
    DirectShareForm.new(category_id: category.id, title: "実チーム限定の投稿", body: "共有です",
                        submission_key: SecureRandom.uuid).save!(member)
  end
end
