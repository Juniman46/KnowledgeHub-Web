require "rails_helper"

RSpec.describe "「整う」の確認から一つの対応結果を掲載する", type: :request do
  let(:team) { Team.create!(name: "時計の点検チーム") }
  let(:password) { "test-outcome-clarification" }
  let(:owner) { join("ユイ") }
  let(:colleague) { join("ミナ") }
  let(:other_name) { "ナオ" }
  let(:category) { Category.find_or_create_by!(name: "設備・備品") }
  let(:record) do
    ConsultationForm.new(category_id: category.id, title: "時計の不調", body: "受付の時計が止まりました。",
                         submission_key: SecureRandom.uuid).save!(owner)
  end
  let(:reply) { "担当者に相談し、設定を変更しました。" }
  let(:suggestion) { "次は予備の電池も確認してはどうでしょう。" }
  let(:memo) { "時計を点検しました。電池を入れ直したら動きました。" }
  let(:originals) { [ reply, suggestion, suggestion, memo ] }
  let!(:versions) do
    members = [ colleague, join("リオ"), join(other_name), owner ]
    members.zip(%w[reply reply reply progress], originals).map do |member, kind, body|
      RecordEntry.publish!(record: record, membership: member, kind: kind, body: body).latest_version
    end
  end
  let(:manual) { "採用しない手入力の下書きです。" }
  let(:fields) do
    get new_team_record_outcome_path(team, record)
    { body: manual, source_version_ids: versions.map(&:id), reply_review: value("outcome[reply_review]") }
  end
  let(:answers) { { "3_0_actor" => "staff", "3_1_battery" => "same" } }
  let(:clarified) { "担当スタッフが時計を点検しました。同じ電池を入れ直したら動きました。" }
  let(:adopted) { [ reply, suggestion, suggestion, clarified ] }
  let(:paragraph) do
    "【結果】\nユイさんの対応メモによると、#{clarified}\n\n【補足】\nミナさんによると、#{reply}\n\n" \
      "リオさん・ナオさんから「#{suggestion}」との提案がありました。"
  end

  before do
    adapter = double("固定応答")
    allow(TextPolisher).to receive(:adapter).and_return(adapter)
    allow(TextPolisher).to receive(:available_for?).with(owner, consultation: true).and_return(true)
    expect(adapter).to receive(:call).with(texts: originals).once.and_return(plan)
    post session_path, params: { email: owner.user.email, password: password }
    expect(response).to redirect_to(account_path)
    post preview_team_record_outcome_path(team, record), params: { outcome: fields }
    expect(response).to have_http_status(:ok)
  end

  it "曖昧な2点だけを一度に聞き、結果を先頭にした要約を再送しても採用元4件を一度だけ残す" do
    expect_questions
    resolve
    expect(response).to have_http_status(:ok)
    expect(page.css(".polish-clarify")).to be_empty
    expect(page.css(".completion-preview > p").map { |node| node.text.strip }).to eq([ paragraph ])
    expect(page.css("[name='outcome[result_text]'], [name='outcome[proposed_result]']")).to be_empty
    expect(page.text).not_to include("今回の結果を補う")
    expect_collapsed_manual_draft
    expect(record.reload.outcome_entry).to be_nil
    texts = page.css("textarea[readonly][name='outcome[proposed_texts][]']").map { |node| node.text.strip }
    expect(texts).to eq(adopted)

    final = fields.merge(adopt: "1", preview_token: value("outcome[preview_token]"),
                         proposed_texts: texts, result_text: "古い入力欄からの追記です。")
    2.times do
      post team_record_outcome_path(team, record), params: { outcome: final }
      expect(response).to have_http_status(:see_other)
    end
    expect(record.reload.status).to eq("completed")
    outcome = record.record_entries.where(kind: "outcome").sole
    expect(outcome.entry_versions.sole.body).to eq(paragraph)
    expect_sources(outcome)
  end

  context "別の人が同じ表示名を使っている場合" do
    let(:other_name) { "リオ" }

    it "同文をまとめても二人の署名は区別し、元の名前を証跡に保存する" do
      resolve
      expect(page.at_css(".completion-preview > p").text).to include("リオ 1さん・リオ 2さんから「#{suggestion}」との提案がありました。")
      final = fields.merge(adopt: "1", preview_token: value("outcome[preview_token]"), proposed_texts: adopted)
      post team_record_outcome_path(team, record), params: { outcome: final }
      expect(response).to have_http_status(:see_other)
      expect(record.reload.outcome_entry.outcome_sources.pluck(:speaker_name)).to eq(%w[ミナ リオ リオ ユイ])
      follow_redirect!
      expect(page.at_css(".record-outcome-sources").text).to include("リオ 1", "リオ 2")
    end
  end

  it "わからないときは推測で主語や電池を補わずに一つの掲載案を作る" do
    resolve(choices: answers.transform_values { "keep" })

    expect(response).to have_http_status(:ok)
    expected = paragraph.sub(clarified, memo)
    expect(page.css(".completion-preview > p").map { |node| node.text.strip }).to eq([ expected ])
    expect(record.reload.outcome_entry).to be_nil
  end

  it "新品を選んだ場合だけ交換と明記し、ほかの発言には補足しない" do
    resolve(choices: answers.merge("3_1_battery" => "new"))

    expect(response).to have_http_status(:ok)
    expected = "担当スタッフが時計を点検しました。新品の電池に交換したら動きました。"
    texts = page.css("textarea[readonly][name='outcome[proposed_texts][]']").map { |node| node.text.strip }
    expect(texts).to eq([ reply, suggestion, suggestion, expected ])
    expect(record.reload.outcome_entry).to be_nil
  end

  it "仲間の主語を代わりに選ぶ回答を追加しても掲載案を作れない" do
    expect(page.css(".polish-excerpt strong").map(&:text).uniq).to eq([ "ユイの原文" ])
    expect(page.css("input[name='answers[0_0_actor]']")).to be_empty
    resolve(choices: answers.merge("0_0_actor" => "staff"))

    expect_rejected
  end

  it "本人分の回答が揃っていても仲間の主語への補足を拒否する" do
    resolve(supplements: { "0_0_actor" => "受付担当" })

    expect_rejected
  end

  it "確認中に選択した発言を減らすと、元の回答で別の掲載案を作れない" do
    resolve(selection: fields.merge(source_version_ids: versions.drop(1).map(&:id)))

    expect_rejected
  end

  it "確認中に返信が訂正されたら、古い版の回答を使わず訂正後の発言を提示する" do
    correction = "時計は別室のものでした。"
    versions.first.entry.correct_body!(member: colleague, body: correction, base_version: 1)
    resolve

    expect_rejected
    expect(page.text).to include(correction)
  end

  def plan
    items = [
      { source_index: 0, parts: [ part(0, "tried", %w[actor]) ] },
      { source_index: 1, parts: [ part(0, "advice") ] },
      { source_index: 2, parts: [ part(0, "advice") ] },
      { source_index: 3, parts: [ part(0, "tried", %w[actor]), part(1, "found", %w[battery]) ] }
    ]
    TextPolisher::SectionPlan.new(items)
  end

  def part(index, heading, ambiguities = [])
    { part_index: index, headings: [ heading ], rewrite: "", ambiguities: ambiguities, candidates: [] }
  end

  def join(name)
    user = create(:user, display_name: name, password: password, email_verified_at: Time.current)
    team.memberships.create!(user: user, role: "member", joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def value(name)
    page.at_css("input[name='#{name}']")["value"]
  end

  def resolve(choices: answers, selection: fields, supplements: {})
    post resolve_team_record_outcome_path(team, record), params: {
      outcome: selection, review_token: value("review_token"), answers: choices, supplements: supplements
    }
  end

  def expect_collapsed_manual_draft
    draft = page.at_css("details.completion-manual:not([open])")
    expect(draft.at_css("summary").text).to eq("手入力の下書きに戻る")
    expect(draft.at_css("textarea[name='outcome[body]']").text.strip).to eq(manual)
  end

  def expect_questions
    expect(page.css(".polish-clarify legend").map(&:text)).to eq(%w[時計を点検したのは誰ですか？ どの電池を使いましたか？])
    expect(page.at_css("input[name='answers[3_0_actor]'][value='staff']")).to be_present
    expect_battery_options
    expect_no_proposal
  end

  def expect_battery_options
    options = page.css("input[name='answers[3_1_battery]']").map { |node| node["value"] }
    expect(options).to contain_exactly("same", "new", "keep")
  end

  def expect_sources(outcome)
    sources = outcome.outcome_sources
    expect(sources.pluck(:source_version_id, :speaker_name, :adopted_text))
      .to eq(versions.map(&:id).zip(%w[ミナ リオ ナオ ユイ], adopted))
    expect(sources.map { |source| source.source_version.body }).to eq(originals)
  end

  def expect_rejected
    expect(response).to have_http_status(:unprocessable_content)
    expect(page.at_css("[role=alert]")).to be_present
    expect_no_proposal
  end

  def expect_no_proposal
    expect(page.css("#outcome-proposal, button[name='outcome[adopt]']")).to be_empty
    expect(record.reload.outcome_entry).to be_nil
    expect(OutcomeSource.count).to be_zero
  end
end
