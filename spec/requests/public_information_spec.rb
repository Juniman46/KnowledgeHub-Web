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

  it "利用規約で「整う」を使う条件と採用・原文保存の選択肢を案内する" do
    get terms_path
    expect_heading("利用規約")
    content = Nokogiri::HTML(response.body).at_css("main").text

    expect(content).to include(
      "文章を整理し、掲載案を作る機能",
      "本番環境では、運営者が指定し、利用を有効にした検証用チームに限り利用できます",
      "「整う」を押したときだけ",
      "新規相談では、入力した相談文だけを送信",
      "現在の相談本文、選んだ対応メモ・返信の本文、任意で入力した「今回の対応・結果」に番号と種類を添えてまとめて1回送信",
      "仲間の発言も対象です",
      "AIが【結果】または【現状】をまとめ、必要に応じて【補足】を添えます。原文と見比べてから採用",
      "要約は採用前も完結後も直接編集できません",
      "完結後の訂正は名前付きで追記",
      "直接共有では、入力した共有内容の本文だけを送信",
      "卒業制作のデモでは架空の情報だけを使い、個人情報、機密情報、実際のお客様情報を入力・選択しない",
      "原文と見比べて内容を確認し、必要に応じて編集してから採用",
      "「整う」を使わず、原文のまま保存"
    )
  end

  it "プライバシーポリシーでOpenAIへの送信条件・対象と本文内の個人情報の扱いを案内する" do
    get privacy_path
    expect_heading("プライバシーポリシー")
    content = Nokogiri::HTML(response.body).at_css("main").text

    expect(content).to include(
      "本番環境では、運営者が指定し、利用を有効にした検証用チームに限り利用できます",
      "新規相談を書く本人、相談を完結する権限のある人または直接共有する本人が「整う」を押したときだけ、文章を整理して掲載案を作るためにOpenAIへ本文を送信",
      "新規相談では、入力した相談文だけを送信",
      "現在の相談本文、選んだ対応メモ・返信の本文、任意で入力した「今回の対応・結果」に番号と種類を添えてまとめて1回送信",
      "下書きは本人だけが閲覧でき、チームには記録ごとの解決件数",
      "ご自身の投稿も、仲間が相談を完結するときに送信される場合があります",
      "「今回の対応・結果」を入力した場合は、その原文と掲載文、記録者名も保存し、チーム内で共有します",
      "直接共有では、入力した共有内容の本文だけを送信",
      "選ばなかった発言、手入力で完結するための下書き、確認画面での回答や補足は送信しません",
      "写真、表題、カテゴリ、表示名などは別項目として添付しません",
      "本文に書かれた氏名や連絡先などは、本文の一部として送信",
      "卒業制作のデモでは架空の情報だけを使い、個人情報、機密情報、実際のお客様情報を入力・選択しない",
      "ナレハブ内の利用者番号と日ごとの送信試行回数",
      "「AIによる要約」として表示します。【結果】または【現状】を先に示し、必要に応じて【補足】を添えます。",
      "発言者と原文を確認できます。要約は直接編集できません",
      "完結後の訂正は名前付きで追記",
      "直接共有の掲載案は内容を確認し、必要に応じて編集してから採用",
      "「整う」を使わず、原文のまま保存"
    )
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
