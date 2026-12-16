require "rails_helper"

RSpec.describe "ナレハブのトップページ", type: :request do
  it "ルートURLにサービス名を表示する" do
    get root_path

    expect(response).to have_http_status(:ok)
    heading = Nokogiri::HTML(response.body).at_css("main h1")
    expect(heading&.text).to eq("ナレハブ")
  end
end
