require "rails_helper"

RSpec.describe "「整う」の送信前の案内", type: :request do
  let(:team) { Team.create!(name: "時計係") }
  let(:user) { create(:user, email_verified_at: Time.current) }
  let(:member) do
    team.memberships.create!(user: user, role: "member", joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end
  let(:record) do
    category = Category.find_or_create_by!(name: "設備・備品")
    ConsultationForm.new(title: "時計の故障", body: "時計が止まりました。", category_id: category.id,
                         submission_key: SecureRandom.uuid).save!(member)
  end

  before do
    member
    post session_path, params: { email: user.email, password: user.password }
    expect(response).to redirect_to(account_path)
    expect(TextPolisher).not_to receive(:adapter)
  end

  it "直接共有の外部送信が無効でも原文の確認へ進める" do
    get share_team_records_path(team)

    expect_disabled_notice
    expect(page.at_css("input[value='共有内容を確認']")).to be_present
  end

  it "相談完結の外部送信が無効でも選んだ原文を使える" do
    open_consultation

    expect_disabled_notice
    expect(page.at_css("button[name='outcome[use_sources]']").text.strip).to eq("選んだ原文を使う")
  end

  it "選べる発言がない相談では手入力だけを案内する" do
    get new_team_record_outcome_path(team, record)

    expect(response).to have_http_status(:ok)
    expect(page.at_css("textarea[name='outcome[body]']")).to be_present
    expect(page.css(".polish-unavailable, #polish-hint")).to be_empty
  end

  context "外部送信を有効にした開発環境の案内" do
    before do
      allow(Rails.env).to receive(:development?).and_return(true)
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with("TEXT_POLISHER_OPENAI_ENABLED").and_return("1")
      allow(ENV).to receive(:[]).with("OPENAI_API_KEY").and_return("fictional-notice-spec-key")
    end

    it "直接共有では押したときだけ入力した共有内容の本文が対象になると案内する" do
      get share_team_records_path(team)

      expect_active_notice
      expect(page.at_css(".polish-info strong").text).to eq("AIが文章を整え、曖昧な点だけ確認します。")
      expect(notice.join).to include(
        "ご自身で「整う」を押したときだけ、文章整理のため、入力した共有内容の本文だけをOpenAIに送信します",
        "掲載案はご自身で確認・編集して採用でき、原文でも保存できます"
      )
      expect(page.at_css("#polish-hint").text).not_to include("今回の対応・結果")
      expect(page.at_css(".polish-safety").text).to include("押すと、入力した共有内容の文章を整えます。")
    end

    it "相談完結では現在の相談本文・選んだ発言・任意入力の送信と要約の構成をボタンのそばに表示する" do
      open_consultation

      expect_active_notice
      expect(page.at_css(".polish-info strong").text).to eq("AIが【結果】または【現状】をまとめ、必要に応じて【補足】を添えます。")
      expect(page.at_css(".polish-info p").text).to eq("現在の相談本文、選んだ発言の本文、入力した「今回の対応・結果」をOpenAIに送信します。")
      explanation = page.at_css("#polish-hint .polish-safety span")
      expect(explanation.children.map(&:text)).to eq([ "押すと、選んだ本文を合わせて文章を整えます。", "", "個人情報は含めないでください" ])
    end

    it "相談完結では空欄時の動作、送らない内容、原文だけで掲載するときの違いを案内する" do
      open_consultation

      expect(page.at_css("#polish-hint details").text).to include(
        "ご自身で「整う」を押したときだけ、本文に番号と種類を添えて1回送ります",
        "「今回の対応・結果」が空欄なら、相談本文と選んだ発言だけを送ります",
        "選ばなかった発言、手入力で完結するための下書き、確認画面での回答は送りません",
        "要約を採用すると、入力した「今回の対応・結果」の原文もチームに共有されます",
        "AIによる要約は原文と見比べて採用できます。直接編集はできません",
        "完結後の訂正は名前付きで追記できます",
        "「選んだ原文を使う」場合は、選んだ発言だけを掲載し、「今回の対応・結果」は含めません"
      )
      expect(page.at_css("#polish-hint").text).not_to include("確認・編集")
    end
  end

  def open_consultation
    RecordEntry.publish!(record: record, membership: member, kind: "progress", body: "予備の時計を借りました。")
    get new_team_record_outcome_path(team, record)
  end

  def expect_disabled_notice
    expect(response).to have_http_status(:ok)
    expect(page.css("#polish-hint, button[aria-describedby='polish-hint']")).to be_empty
    expect(page.text).not_to include("このチームでは「整う」を利用できません")
    expect_inert_button
    expect_unavailable_note
  end

  def expect_inert_button
    buttons = page.css(".polish-unavailable button")
    expect(buttons.size).to eq(1)
    button = buttons.first
    expect(button.ancestors("form")).to be_empty
    expect(button.keys & %w[form formaction name value data-action onclick]).to be_empty
  end

  def expect_unavailable_note
    selector = "button[type='button'][disabled][aria-describedby='polish-unavailable-note']"
    expect(page.css(selector).map { |button| button.text.strip }).to eq([ "整う" ])
    expect(page.css("#polish-unavailable-note").map(&:text)).to eq([ "AIによる文章整理機能は今後提供予定です。体験チームでは、原文と整理後の例を見比べられます。" ])
  end

  def expect_active_notice
    expect(page.css(".polish-unavailable, #polish-unavailable-note")).to be_empty
    expect(notice.join).to include(
      "写真・表題・表示名は別途添付しません。本文の氏名・連絡先も送信対象です",
      "卒制デモでは架空の情報だけを使い、個人情報・機密情報・実際のお客様情報は入力・選択しない"
    )
  end

  def notice
    expect(response).to have_http_status(:ok)
    button = page.at_css("#polish-hint + button[aria-describedby='polish-hint']")
    expect(button.text.strip).to eq("整う")
    button.previous_element.css("p").map(&:text)
  end

  def page
    Nokogiri::HTML(response.body)
  end
end
