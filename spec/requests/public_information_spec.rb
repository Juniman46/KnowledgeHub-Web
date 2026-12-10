require "rails_helper"

RSpec.describe "ログイン前のサービス案内", type: :request do
  { "ログイン" => :new_session_path, "新規登録" => :new_registration_path }.each do |origin, route|
    %w[利用規約 プライバシーポリシー].each do |document|
      it "#{origin}から#{document}を読んで元の画面に戻れる" do
        get public_send(route)
        follow_link(document)
        expect_heading(document)
        expect(Nokogiri::HTML(response.body).at_css("main").text).to include("Team Unlock")
        expect(follow_link("#{origin}に戻る")).to eq(public_send(route))
        expect_heading(origin)
      end
    end
  end

  %w[利用規約 プライバシーポリシー お問い合わせ].each do |destination|
    it "新規登録からサイトマップ経由で#{destination}を開き、同じ経路で戻れる" do
      get new_registration_path
      follow_link("サイトマップ")
      expect_heading("サイトマップ")
      follow_link(destination)
      expect_heading(destination)
      follow_link("サイトマップに戻る")
      expect_heading("サイトマップ")
      expect(follow_link("新規登録に戻る")).to eq(new_registration_path)
      expect_heading("新規登録")
    end
  end

  it "利用規約からプライバシーポリシーとお問い合わせを読んでも登録画面に戻れる" do
    get new_registration_path
    follow_link("利用規約")
    follow_link("プライバシーポリシー")
    expect_heading("プライバシーポリシー")
    follow_link("お問い合わせ")
    expect_heading("お問い合わせ")
    expect(follow_link("新規登録に戻る")).to eq(new_registration_path)
  end

  it "お問い合わせはログインせずにGoogleフォームの回答用リンクを確認できる" do
    get contact_path
    expect_heading("お問い合わせ")
    form_link = Nokogiri::HTML(response.body).css("a[href]").find { |link| link.text.strip == "お問い合わせフォームを開く" }
    expect(form_link).to be_present
    full_url = %r{\Ahttps://docs\.google\.com/forms/d/(?:e/)?[\w-]+/viewform(?:\?.*)?\z}
    short_url = %r{\Ahttps://forms\.gle/[\w-]+(?:\?.*)?\z}
    expect(form_link["href"]).to match(full_url).or match(short_url)
  end

  it "許可していない戻り先を受け取っても、サイトマップに戻れる" do
    get privacy_path, params: { from: "https://example.test/elsewhere", via: "//example.test/elsewhere" }
    expect_heading("プライバシーポリシー")
    expect(follow_link("サイトマップに戻る")).to eq(sitemap_path)
    expect_heading("サイトマップ")
  end

  def follow_link(label)
    link = Nokogiri::HTML(response.body).css("a[href]").find { |element| element.text.strip == label }
    expect(link).to be_present
    get link["href"]
    link["href"]
  end

  def expect_heading(text)
    expect(response).to have_http_status(:ok)
    expect(Nokogiri::HTML(response.body).at_css("main h1")&.text&.strip).to eq(text)
  end
end
