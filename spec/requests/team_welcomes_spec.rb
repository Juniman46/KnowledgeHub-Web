require "rails_helper"

RSpec.describe "初回のチーム参加", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:user) { create(:user, email_verified_at: Time.current) }
  let(:team) { Team.create!(name: "北浜スタジオ") }
  let(:other_team) { Team.create!(name: "南浜スタジオ") }

  it "参加待ちから歓迎を経て記録一覧に進み、再ログイン後は一覧を直接開ける" do
    record = create_record_before_joining
    sign_in
    expect_join_choices
    expect(response.body).not_to include(team.name, record.title)

    membership = add_member(team)
    open_team_from_account(team)
    expect(response).to redirect_to(team_welcome_path(team))
    follow_redirect!
    expect_welcome(team)
    expect(response.body).not_to include(record.title)
    expect(membership.reload.welcome_seen_at).to be_nil

    expect { get team_welcome_path(team) }.not_to(change { membership.reload.welcome_seen_at })
    expect_welcome(team)
    form = page_html.at_css("form[action='#{team_welcome_path(team)}'][method='post']")
    expect(form.at_css("button").text.strip).to eq("チームの記録を見る")
    expect { post form["action"] }.to change { membership.reload.welcome_seen_at }.from(nil)
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(team_records_path(team))
    follow_redirect!
    expect_default_record_list(record)

    delete session_path
    expect(response).to redirect_to(new_session_path)
    sign_in
    open_team_from_account(team)
    expect_default_record_list(record)
  end

  it "一覧を開くチームを選べて、もう一方の歓迎状態は独立している" do
    membership = add_member(team)
    other_membership = add_member(other_team)
    sign_in
    expect(page_text("a[href='#{team_records_path(other_team)}']")).to eq(other_team.name)
    open_team_from_account(team)
    expect(response).to redirect_to(team_welcome_path(team))
    follow_redirect!
    expect_welcome(team)
    expect(response.headers["Cache-Control"]).to include("no-store")

    post team_welcome_path(team)
    expect(response).to redirect_to(team_records_path(team))
    expect(membership.reload.welcome_seen_at).to be_present
    expect(other_membership.reload.welcome_seen_at).to be_nil

    get team_welcome_path(team)
    expect(response).to redirect_to(team_records_path(team))
    open_team_from_account(other_team)
    expect(response).to redirect_to(team_welcome_path(other_team))
    follow_redirect!
    expect_welcome(other_team)
  end

  it "同じ所属が確認ボタンを再送しても最初の日時を保持する" do
    membership = add_member(team)
    sign_in
    get team_welcome_path(team)

    expect { post team_welcome_path(team) }.to change { membership.reload.welcome_seen_at }.from(nil)

    travel 1.hour do
      expect { post team_welcome_path(team) }.not_to(change { membership.reload.welcome_seen_at })
      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(team_records_path(team))
    end
  end

  it "未確認のメンバーは記録一覧や投稿の入口を直接開いても歓迎画面に進む" do
    membership = add_member(team)
    sign_in

    paths = [ team_records_path(team, sort: "title"), ask_team_records_path(team), share_team_records_path(team) ]
    paths.each do |path|
      get path
      expect(response).to redirect_to(team_welcome_path(team))
    end
    expect(membership.reload.welcome_seen_at).to be_nil
  end

  it "未ログインで歓迎の閲覧や確認を試みるとログイン画面に進む" do
    membership = add_member(team)

    get team_welcome_path(team)
    expect(response).to redirect_to(new_session_path)
    post team_welcome_path(team)
    expect(response).to redirect_to(new_session_path)
    expect(membership.reload.welcome_seen_at).to be_nil
  end

  it "別チームの所属から対象チームの歓迎を閲覧・確認できない" do
    add_member(other_team)
    target_membership = add_member(team, user: create(:user))
    sign_in

    expect_welcome_forbidden
    expect(target_membership.reload.welcome_seen_at).to be_nil
  end

  it "退会済みの所属から歓迎を閲覧・確認できない" do
    membership = add_member(team, left_at: 1.day.ago)
    sign_in

    expect_welcome_forbidden
    expect(membership.reload.welcome_seen_at).to be_nil
  end

  it "確認済みの所属を退会後に再加入すると新しい所属では初回から始まる" do
    add_member(team, left_at: 1.day.ago, welcome_seen_at: 2.days.ago)
    new_membership = add_member(team, joined_at: Time.current)
    sign_in

    open_team_from_account(team)
    expect(response).to redirect_to(team_welcome_path(team))
    follow_redirect!
    expect_welcome(team)
    expect(new_membership.reload.welcome_seen_at).to be_nil
  end

  def add_member(team, **attributes)
    team.memberships.create!(user: user, role: "member", joined_at: 3.days.ago, **attributes)
  end

  def create_record_before_joining
    author = add_member(team, user: create(:user), joined_at: 2.weeks.ago)
    team.records.create!(opened_by_membership: author, title: "交換窓口を確認した", origin: "consultation", status: "open",
                         created_at: 1.week.ago)
  end

  def expect_join_choices
    expect(page_text("h1")).to eq("ナレハブへようこそ！")
    get account_path(code: 1)
    expect(page_text("h1")).to eq("チームへの参加待ち")
  end

  def sign_in
    post session_path, params: { email: user.email, password: user.password }
    expect(response).to redirect_to(account_path)
    follow_redirect!
  end

  def open_team_from_account(team)
    get account_path
    link = page_html.at_css("a[href='#{team_records_path(team)}']")
    expect(link.text.strip).to eq(team.name)
    get link["href"]
  end

  def expect_welcome(team)
    expect(response).to have_http_status(:ok)
    expect(page_text("h1")).to eq("ようこそ！")
    expect(response.body).to include(team.name)
  end

  def expect_default_record_list(record)
    expect(response).to have_http_status(:ok)
    selectors = [ "h1", ".records-category[aria-current='true']", ".records-sort [aria-current='true']" ]
    expect(selectors.map { |selector| page_text(selector) }).to eq(%w[チームの記録 すべて 更新順])
    expect(response.body).to include(record.title)
  end

  def expect_welcome_forbidden
    %i[get post].each do |method|
      public_send(method, team_welcome_path(team))
      expect(response).to have_http_status(:not_found)
      expect(response.body).not_to include(team.name)
    end
  end

  def page_text(selector)
    page_html.at_css(selector).text.strip
  end

  def page_html
    Nokogiri::HTML(response.body)
  end
end
