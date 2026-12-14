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
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with("TEXT_POLISHER_OPENAI_ENABLED").and_return("1")
    expect(TextPolisher).not_to receive(:adapter)
  end

  it "直接共有では外部送信が無効で原文のまま保存できるとボタンの近くに案内する" do
    get share_team_records_path(team)

    expect(notice).to eq(disabled_notice)
  end

  it "相談完結では外部送信が無効で原文のまま保存できるとボタンの近くに案内する" do
    open_consultation

    expect(notice).to eq(disabled_notice)
  end

  context "外部送信を有効にした開発環境の案内" do
    before { allow(Rails.env).to receive(:development?).and_return(true) }

    it "直接共有では押したときだけ入力した対応結果の本文が対象になると案内する" do
      get share_team_records_path(team)

      expected = [
        "「整う」が利用できる場合、ご自身で「整う」を押したときだけ、文章を整理するために入力した対応結果の本文だけをOpenAIに送信します。",
        "写真・表題・表示名などは別途添付しません。本文に書いた氏名や連絡先なども送信対象です。個人情報や機密情報は、先に本文から取り除いてください。",
        "掲載案はご自身で確認してから採用できます。原文のまま保存することもできます。"
      ]
      expect(notice).to eq(expected)
    end

    it "相談完結では押したときだけ選択した発言本文が対象になると案内する" do
      open_consultation

      expected = [
        "「整う」が利用できる場合、ご自身で「整う」を押したときだけ、文章を整理するために選んだ発言の本文だけをOpenAIに送信します。",
        "写真・表題・表示名などは別途添付しません。本文に書いた氏名や連絡先なども送信対象です。個人情報や機密情報は先に取り除いてください。取り除けない発言は選ばないでください。",
        "掲載案はご自身で確認してから採用できます。原文のまま保存することもできます。"
      ]
      expect(notice).to eq(expected)
    end
  end

  def open_consultation
    RecordEntry.publish!(record: record, membership: member, kind: "progress", body: "予備の時計を借りました。")
    get new_team_record_outcome_path(team, record)
  end

  def disabled_notice
    [ "現在は「整う」の外部送信が無効です。本文はOpenAIに送信されません。AIを使わず、原文のまま保存できます。" ]
  end

  def notice
    expect(response).to have_http_status(:ok)
    button = Nokogiri::HTML(response.body).at_css("#polish-hint + button[aria-describedby='polish-hint']")
    expect(button.text.strip).to eq("整う")
    button.previous_element.css("p").map(&:text)
  end
end
