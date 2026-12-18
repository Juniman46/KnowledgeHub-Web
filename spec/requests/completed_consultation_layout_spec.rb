require "rails_helper"

RSpec.describe "完結した相談の表示", type: :request do
  let(:team) { Team.create!(name: "貸出窓口") }
  let(:owner) { member("ユイ") }
  let(:colleague) { member("Candy") }
  let(:record) do
    team.records.create!(opened_by_membership: owner, title: "リングの数", origin: "consultation", status: "completed")
  end

  before do
    post session_path, params: { email: owner.user.email, password: owner.user.password }
  end

  it "訂正済みの相談文を結果より上に一度だけ表示し、版と訂正リンクを保つ" do
    original = publish("original", "リングが6個必要です。")
    question = "リングが7個必要です。\n予備を借りられますか？"
    original.correct_body!(member: owner, body: question, base_version: 1)
    publish("outcome", "受付で借りられました。")

    page = detail
    expect(page.at_css("main").text.scan(question).size).to eq(1)
    expect(page.css("#outcome-question-body").map(&:text)).to eq([ question ])
    expect(page.at_css(".record-question + .record-outcome")).to be_present
    expect(page.at_css(".completion-caption").text).to include("ユイ", "第2版")
    expect(page.at_css(".completion-question button")["aria-controls"]).to eq("outcome-question-body")
    expect(page.at_css(".record-question").text).to include("訂正履歴を見る", "この投稿を訂正する")
    expect(page.at_css(".record-history")).to be_nil
  end

  it "掲載時の版と最新の履歴を別々に畳み、助かったと追記は履歴の外に置く" do
    publish("original", "リングを借りられますか？")
    reply = publish("reply", "事務所に1個あります。", colleague)
    publish("progress", "予備を借りに行きました。")
    outcome = publish("outcome", "7個そろいました。")
    OutcomeSource.capture!(outcome, [ reply.latest_version.id ], adopted_texts: [ reply.latest_version.body ])
    reply.correct_body!(member: colleague, body: "受付に1個あります。", base_version: 1)
    addendum = publish("addendum", "返却も受付です。", colleague)

    page = detail
    comparison = page.at_css(".record-outcome + .record-outcome-sources details")
    expect(comparison["open"]).to be_nil
    expect(comparison.text).to include("事務所に1個あります。", "第1版")
    actions = page.at_css(".record-outcome-sources + .outcome-actions")
    expect(actions.at_css("#helpful_record_entry_#{outcome.id} button").text).to eq("助かった")
    expect(actions.at_css("details.record-addenda textarea")).to be_present
    expect(page.css(".record-helpful").map { |box| box["id"] }).to eq(
      [ "helpful_record_entry_#{outcome.id}", "helpful_record_entry_#{addendum.id}" ]
    )
    history = page.at_css("details.record-history")
    expect(history["open"]).to be_nil
    expect(history.at_css("summary").text).to include("やり取りの履歴", "2件", "仲間の返信 1件・対応メモ 1件")
    expect(history.text).to include("Candy", "受付に1個あります。", "訂正履歴を見る", "予備を借りに行きました。")
    expect(history.text).not_to include("事務所に1個あります。", "この投稿を訂正する", "助かった", "返却も受付です。")
  end

  def member(name)
    user = create(:user, display_name: name, email_verified_at: Time.current)
    team.memberships.create!(user: user, role: "member", joined_at: 1.week.ago, welcome_seen_at: Time.current)
  end

  def publish(kind, body, author = owner)
    RecordEntry.publish!(record: record, membership: author, kind: kind, body: body)
  end

  def detail
    get team_record_path(team, record)
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body)
  end
end
