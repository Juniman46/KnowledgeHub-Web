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

  context "外部送信を有効にした開発環境の案内" do
    before do
      allow(Rails.env).to receive(:development?).and_return(true)
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with("TEXT_POLISHER_OPENAI_ENABLED").and_return("1")
      allow(ENV).to receive(:[]).with("OPENAI_API_KEY").and_return("fictional-notice-spec-key")
    end

    it "直接共有では押したときだけ入力した対応結果の本文が対象になると案内する" do
      get share_team_records_path(team)

      expect_active_notice("入力した対応結果の本文だけ")
      expect(page.at_css(".polish-safety").text).to include("押すと、入力した対応結果の文章を整えます。")
    end

    it "相談完結では押したときだけ選択した発言本文が対象になると案内する" do
      open_consultation

      expect_active_notice("選んだ発言の本文だけ")
      expect(page.at_css(".polish-info").text).to include("選んだ本文だけをOpenAIに送信します。")
      explanation = page.at_css("#polish-hint .polish-safety span")
      expect(explanation.children.map(&:text)).to eq([ "押すと、選んだ本文を合わせて文章を整えます。", "", "個人情報は含めないでください" ])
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
  end

  def expect_active_notice(target)
    expect(page.at_css(".polish-info strong").text).to eq("AIが文章を整え、曖昧な点だけ確認します。")
    expect(notice.join).to include(
      "ご自身で「整う」を押したときだけ、文章整理のため、#{target}をOpenAIに送信します",
      "掲載案はご自身で確認・編集して採用でき、原文でも保存できます",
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
