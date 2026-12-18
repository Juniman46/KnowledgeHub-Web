require "rails_helper"

RSpec.describe "直接共有で「整う」の確認に答える", type: :request do
  let(:team) { Team.create!(name: "設備の担当チーム") }
  let(:user) { create(:user, display_name: "ユイ", email_verified_at: Time.current) }
  let(:membership) do
    team.memberships.create!(user: user, role: "member", joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end
  let(:category) { Category.find_or_create_by!(name: "設備・備品") }
  let(:original) { "時計と照明を点検し、それを交換しました。" }
  let(:fields) do
    get share_team_records_path(team)
    { title: "設備の点検", category_id: category.id, body: original, submission_key: value("direct_share[submission_key]") }
  end
  let(:answers) { { "0_0_actor" => "staff", "0_0_object" => "option0" } }
  let(:plan) do
    part = { part_index: 0, headings: %w[tried], rewrite: "", ambiguities: %w[actor object], candidates: %w[時計 照明] }
    TextPolisher::SectionPlan.new([ { source_index: 0, parts: [ part ] } ])
  end

  before do
    adapter = instance_double(TextPolisher::OpenAiResponses)
    allow(TextPolisher).to receive(:available_for?).with(membership).and_return(true)
    allow(TextPolisher).to receive(:adapter).and_return(adapter)
    expect(adapter).to receive(:call).once.with(texts: [ original ]).and_return(plan)
    post session_path, params: { email: user.email, password: user.password }
    expect(response).to redirect_to(account_path)
    post polish_share_team_records_path(team), params: { direct_share: fields }
    expect(response).to have_http_status(:ok)
  end

  it "原文を一度だけ示して主語と対象をまとめて聞き、AIに再送せず一つの掲載案を採用できる" do
    expect(page.css(".polish-excerpt p").map(&:text)).to eq([ original ])
    expect(page.css("legend").map(&:text)).to eq(%w[誰が対応しましたか？ 何を対象にしましたか？])
    expect(page.at_css("input[name='answers[0_0_actor]'][value='staff'][required]")).to be_present
    expect(page.at_css("input[name='answers[0_0_object]'][value='option0'][required]")).to be_present
    expect(value("direct_share[body]")).to eq(original)
    expect(proposals).to be_empty
    resolve
    proposal = "担当スタッフが時計と照明を点検し、時計を交換しました。"
    expect_proposal(proposal)
    expect(page.css("[name='review_token']")).to be_empty

    post confirm_share_team_records_path(team), params: {
      direct_share: fields, use_proposal: "1", source_token: value("source_token"), proposal_body: proposal
    }
    post publish_share_team_records_path(team), params: { confirmation: value("confirmation") }
    expect(response).to have_http_status(:see_other)
    record = team.records.sole
    expect(record.original_entry.published_version.body).to eq(original)
    expect(record.outcome_entry.published_version.body).to eq(proposal)
  end

  it "未回答なら選択と入力を残し、同じ画面で残りを選んで役割を補える" do
    partial = { "0_0_actor" => "custom" }
    supplements = { "0_0_actor" => "受付担当" }
    resolve(answers: partial, supplements: supplements)
    expect_rejected
    expect(page.at_css("input[name='answers[0_0_actor]'][checked]")["value"]).to eq("custom")
    expect(value("supplements[0_0_actor]")).to eq("受付担当")

    resolve(answers: partial.merge("0_0_object" => "option1"), supplements: supplements)
    expect_proposal("受付担当が時計と照明を点検し、照明を交換しました。")
  end

  it "わからない箇所だけを原文のまま残せる" do
    resolve(answers: answers.merge("0_0_actor" => "keep"))
    expect_proposal("時計と照明を点検し、時計を交換しました。")
  end

  it "補わずに進むときは途中までの回答も反映しない" do
    expect(page.at_css("[name='skip_questions'][value='1'][formnovalidate]")).to be_present
    resolve(answers: answers.except("0_0_object"), skip_questions: "1")
    expect_proposal(original)
  end

  it "提示していない対象を拒否する" do
    resolve(answers: answers.merge("0_0_object" => "option2"))
    expect_rejected
  end

  it "役割の文字数制限をサーバーでも確認する" do
    resolve(answers: answers.merge("0_0_actor" => "custom"), supplements: { "0_0_actor" => "あ" * 31 })
    expect_rejected
  end

  it "確認用の署名が改ざんされていれば掲載案を作らない" do
    resolve(review_token: "#{value('review_token')}x")
    expect_rejected
  end

  it "別の本文に以前の回答や掲載案を流用できない" do
    resolve(direct_share: fields.merge(body: "点検を延期しました。"))
    expect_rejected
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def value(name)
    page.at_css("input[name='#{name}']")["value"]
  end

  def resolve(overrides = {})
    params = { direct_share: fields, review_token: value("review_token"), answers: answers }
    post resolve_share_team_records_path(team), params: params.merge(overrides)
  end

  def proposals
    page.css("textarea[name='proposal_body']").map { |node| node.text.strip }
  end

  def expect_proposal(proposal)
    expect(response).to have_http_status(:ok)
    expect(proposals).to eq([ proposal ])
    expect(team.records).to be_empty
  end

  def expect_rejected
    expect(response).to have_http_status(:unprocessable_content)
    expect(page.css("[name='proposal_body'], [name='confirmation']")).to be_empty
    expect(team.records).to be_empty
  end
end
