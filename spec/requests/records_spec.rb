require "rails_helper"

RSpec.describe "チームの記録一覧", type: :request do
  let(:team) { Team.create!(name: "北浜スタジオ") }
  let(:other_team) { Team.create!(name: "南浜スタジオ") }
  let(:user) { create(:user, email_verified_at: Time.current) }
  let!(:record) { create_record(team, "フットバーの交換窓口を確認した") }

  it "手動で追加されたメンバーはアカウント画面から参加前の記録を読める" do
    team.memberships.create!(user: user, role: "member", joined_at: record.created_at + 1.day)
    other_record = create_record(other_team, "音響設備の修理を依頼した")
    sign_in
    follow_redirect!
    link = Nokogiri::HTML(response.body).at_css("a[href='#{team_records_path(team)}']")
    expect(link).to be_present

    get link["href"]

    expect(response).to have_http_status(:ok)
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(response.body).to include(record.title)
    expect(response.body).not_to include(other_record.title)
  end

  it "未ログインの利用者は記録一覧からログイン画面へ移動する" do
    get team_records_path(team)

    expect(response).to redirect_to(new_session_path)
    expect(response.body).not_to include(record.title)
  end

  it "登録済みでもチーム未所属なら記録を読めない" do
    sign_in

    get team_records_path(team)

    expect(response).to have_http_status(:not_found)
    expect(response.body).not_to include(record.title)
  end

  it "別チームのメンバーは対象チームの記録を読めない" do
    other_team.memberships.create!(user: user, role: "member", joined_at: 1.day.ago)
    sign_in

    get team_records_path(team)

    expect(response).to have_http_status(:not_found)
    expect(response.body).not_to include(record.title)
  end

  it "退会済みのメンバーは対象チームの記録を読めない" do
    team.memberships.create!(user: user, role: "member", joined_at: 2.days.ago, left_at: 1.day.ago)
    sign_in

    get team_records_path(team)

    expect(response).to have_http_status(:not_found)
    expect(response.body).not_to include(record.title)
  end

  def sign_in
    post session_path, params: { email: user.email, password: user.password }
    expect(response).to redirect_to(account_path)
  end

  def create_record(team, title)
    author = team.memberships.create!(user: create(:user), role: "member", joined_at: 2.weeks.ago)
    team.records.create!(opened_by_membership: author, title: title, origin: "consultation", status: "open",
                         created_at: 1.week.ago)
  end
end
