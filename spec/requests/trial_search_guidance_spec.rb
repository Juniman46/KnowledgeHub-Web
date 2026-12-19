require "rails_helper"

RSpec.describe "体験の検索案内", type: :request do
  let(:user) { create(:user, email_verified_at: Time.current) }
  let(:trial) { PersonalTrial.start!(user) }

  before do
    %w[設備・備品 お客様対応].each { |name| Category.find_or_create_by!(team_id: nil, name: name) }
    post session_path, params: { email: user.email, password: user.password }
  end

  it "初期表示からリングを探せて、結果にリングの記録があるときだけ次の案内を出す" do
    get team_records_path(trial)
    welcome = page.at_css(".guided-trial-list-intro")
    expect(welcome.text).to include("体験チームへようこそ！", "投稿や返信は、あなただけに見えます。")
    expect(page.css(".record-card").size).to eq(9)
    link = page.at_css('.guided-trial-challenge a[data-record-search-trigger="true"]')
    expect(link.text).to eq("「リング」で探してみる")

    get link["href"]
    expect(page.at_css(".guided-trial-count").text).to eq("2件")
    expect(page.at_css(".guided-trial-discovery h2").text).to eq("仲間の経験が見つかりました！")
    expect(page.at_css('.guided-trial-progress [aria-current="step"]').text).to eq("② まとめる")
    expect(page.at_css(".guided-trial-list-intro h2")).to be_nil

    get team_records_path(trial), params: { q: "リング", kind: "open" }
    expect(page.at_css(".guided-trial-count").text).to eq("0件")
    expect(page.at_css(".guided-trial-discovery")).to be_nil
    expect(page.at_css(".records-search-results a[href='#q']")).to be_present
    expect(page.at_css(".guided-trial-post-actions").text).to include("みんなに聞く")
  end

  it "練習以外の完結があってもチュートリアルを完了と表示しない" do
    trial.update!(trial_completed_at: Time.current)
    get team_records_path(trial)
    expect(page.at_css('.guided-trial-progress [aria-current="step"]').text).to eq("① 探す")
    expect(page.at_css(".guided-trial-challenge")).to be_present
  end

  def page
    Nokogiri::HTML(response.body)
  end
end
