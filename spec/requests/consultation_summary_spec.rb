require "rails_helper"
require "net/http"

RSpec.describe "4人の発言を結果と補足に分けた相談のAI要約", type: :request do
  let(:password) { "test-consultation-summary" }
  let(:team) { Team.create!(name: "リングの確認チーム") }
  let(:owner) { join_team("ユイ") }
  let(:record) do
    category = Category.find_or_create_by!(name: "設備・備品")
    ConsultationForm.new(category_id: category.id, title: "リングの数", body: "今日のクラスにリングが7個必要です。",
                         submission_key: SecureRandom.uuid).save!(owner)
  end
  let(:schedule) { "私が予約表を確認したところ、隣のクラスは今日だけ19時から18時に変更されていました。" }
  let(:allocation) { "青いテープの2個は隣のクラス用で、こちらで使えるのは6個です。" }
  let(:candy_reply) { "ごめん、今これ見た！！！！！！#{schedule}#{allocation}棚の下の箱の中身はタオルやで。" }
  let(:inventory) { "棚にはリングが8個ありました。" }
  let(:spare) { "受付に予備が1個あります。" }
  let(:result) { "受付で予備を1個借り、必要な7個がそろいました。" }
  let(:paragraph) do
    "【結果】\nユイさんの対応メモによると、#{result}\n\n【補足】\nミナさんによると、#{inventory}\n\n" \
      "Candyさんが予約表を確認したところ、隣のクラスは今日だけ19時から18時に変更されていました。#{allocation}\n\nナオさんによると、#{spare}"
  end
  let!(:versions) do
    [ publish(join_team("ミナ"), inventory), publish(join_team("Candy"), candy_reply),
      publish(join_team("ナオ"), spare), publish(owner, result, kind: "progress") ]
  end
  let(:selection) { { source_version_ids: versions.map(&:id), reply_review: value("reply_review") } }
  let(:adoption) do
    texts = page.css("textarea[name='outcome[proposed_texts][]'][readonly]").map { |field| field.text.strip }
    selection.merge(adopt: "1", preview_token: value("preview_token"), proposed_texts: texts)
  end

  before do
    allow(TextPolisher::Settings).to receive(:api_key_for).and_return("fictional-summary-key")
    http = instance_spy(Net::HTTP)
    allow(Net::HTTP).to receive(:new).with("api.openai.com", 443, nil).and_return(http)
    expect(http).to receive(:request).once.and_return(fixed_response)
    post session_path, params: { email: owner.user.email, password: password }
    get new_team_record_outcome_path(team, record)
    post preview_team_record_outcome_path(team, record), params: { outcome: selection }
    expect(response).to have_http_status(:ok)
  end

  it "結果を先頭に、長い返信の途中の時刻・条件・数量を残し、表示した要約と根拠をそのまま公開する" do
    expect(page.at_css(".completion-preview").text).to include("AIによる要約")
    expect(page.css(".completion-preview > p").map(&:text)).to eq([ paragraph ])
    expect(page.css(".completion-preview .outcome-summary-heading").map { |node| node.text.chomp }).to eq(%w[【結果】 【補足】])
    expect(page.css(".completion-evidence mark").map(&:text)).to eq([ inventory, schedule, allocation, spare, result ])
    expect(adoption[:proposed_texts]).to eq([ inventory, schedule + allocation, spare, result ])

    adopt
    expect(response).to have_http_status(:see_other)
    entry = record.reload.outcome_entry
    expect(entry.published_version.body).to eq(paragraph)
    expect(entry.summary_evidence.fetch("original_version_id")).to eq(record.original_entry.displayed_version.id)
    expect(entry.summary_evidence.fetch("parts")).to eq([ [ 0 ], [ 1, 2 ], [ 0 ], [ 0 ] ])
    sources = entry.outcome_sources.pluck(:source_version_id, :speaker_name, :adopted_text)
    expect(sources).to eq(versions.map(&:id).zip(%w[ミナ Candy ナオ ユイ], adoption[:proposed_texts]))

    get team_record_path(team, record)
    expect(page.css(".record-outcome .consultation-body").map(&:text)).to eq([ paragraph ])
    expect(page.css(".record-outcome .outcome-summary-heading").map { |node| node.text.chomp }).to eq(%w[【結果】 【補足】])
    evidence = page.css(".record-outcome-sources li")[1]
    expect(evidence.text).to include("Candy", candy_reply)
    expect(evidence.css("mark").map(&:text)).to eq([ schedule, allocation ])
  end

  it "一覧だけは結果の見出しを本文と同じ行にし、補足3段落の発言者と全文を表示する" do
    adopt
    get team_records_path(team)
    expect(page.at_css(".record-summary").text).to eq("【結果】ユイさんの対応メモによると、#{result}")
    expect(page.at_css(".record-summary-clamped")).to be_nil
    notes = page.at_css("details.record-supplements")
    expect(notes["open"]).to be_nil
    expect(notes.at_css("summary").text).to include("3件", "ミナ・Candy・ナオ")
    expect(notes.css("p").map(&:text)).to eq(paragraph.split("【補足】\n").last.split("\n\n"))
  end

  it "補足の検索語が見えるように開く。結果だけの一致では閉じたままにする" do
    adopt
    get team_records_path(team), params: { q: "candy" }
    expect(page.css("details.record-supplements[open] mark").map(&:text)).to eq([ "Candy" ])
    get team_records_path(team), params: { q: "受付で予備" }
    expect(page.at_css(".record-supplements")["open"]).to be_nil
    expect(page.at_css(".record-summary mark").text).to eq("受付で予備")
  end

  context "仲間の返信に条件があるとき" do
    let(:inventory) { "ただし、青いテープの2個は隣のクラス専用です。" }

    it "確認時から完結後まで例外を発言者付きで本文に残し、補足に重複させない" do
      proposal = page.at_css(".completion-preview > p").text
      condition = "ミナさんによると、#{inventory}"
      expect(proposal.split("【補足】").first).to include(condition)
      adopt
      expect(record.reload.outcome_entry.latest_version.body).to eq(proposal)
      get team_records_path(team)
      expect(page.at_css(".record-summary").text).to include(condition)
      expect(page.at_css(".record-supplements").text).not_to include("ミナ")
      expect(page.at_css(".supplements-speakers").text).to eq("Candy・ナオ")
    end

    it "従来の保存本文で補足にある例外も、本文を更新せず一覧の見える位置に出す" do
      adopt
      version = record.reload.outcome_entry.latest_version
      version.update!(body: paragraph)
      get team_records_path(team)
      expect(page.at_css(".record-summary").text).to include(inventory)
      expect(page.at_css(".record-supplements").text).not_to include(inventory)
      expect(version.reload.body).to eq(paragraph)
    end
  end

  context "相談を訂正してから要約したとき" do
    let(:body) { "今日のクラスは7人です。\nリングが7個必要です。" }
    let(:record) do
      super().tap { |item| item.original_entry.correct_body!(member: owner, body: body, base_version: 1) }
    end

    it "初期HTMLでは要約の直前に最新の相談全文を一度だけ表示する" do
      document = page
      question = document.at_css(".completion-question .consultation-body")
      expect(question.text).to eq(body)
      expect(question.ancestors("details")).to be_empty
      expect(document.at_css(".completion-question button[hidden]")).to be_present
      expect(document.at_css(".completion-question + .completion-preview > p").text).to eq(paragraph)
      expect(document.text.scan(body).size).to eq(1)
      expect(document.text).not_to include("今日のクラスにリングが7個必要です。")
    end
  end

  it "要約の署名が書き換えられたら完結しない" do
    adopt(preview_token: "x#{adoption.fetch(:preview_token)}")
    expect(response).to have_http_status(:unprocessable_content)
    expect(record.reload).to have_attributes(status: "open", outcome_entry: nil)
  end

  it "選択した発言が同じでも、参考にした相談の原文が訂正されたら以前の要約では完結しない" do
    correction = record.original_entry.correct_body!(member: owner, body: "必要なリングは9個です。", base_version: 1)
    expect(correction).to eq(:corrected)
    adopt
    expect(response).to have_http_status(:unprocessable_content)
    expect(record.reload).to have_attributes(status: "open", outcome_entry: nil)
  end

  it "完結した本人でも、公開された要約の全文を訂正できない" do
    adopt
    expect(response).to have_http_status(:see_other)
    entry = record.reload.outcome_entry
    patch team_record_entry_correction_path(team, record, entry),
          params: { correction: { body: "使えるリングは8個です。（Candy）", base_version: 1 } }
    expect(response).to have_http_status(:not_found)
    expect(entry.reload.entry_versions.sole.body).to eq(paragraph)
  end

  def join_team(name)
    user = create(:user, display_name: name, password: password, email_verified_at: Time.current)
    team.memberships.create!(user: user, role: "member", joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end

  def publish(member, text, kind: "reply")
    RecordEntry.publish!(record: record, membership: member, kind: kind, body: text).latest_version
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def value(name)
    page.at_css("input[name='outcome[#{name}]']")["value"]
  end

  def adopt(**changes)
    post team_record_outcome_path(team, record), params: { outcome: adoption.merge(changes) }
  end

  def fixed_response
    labels = [ %w[found], %w[omit found found omit], %w[found], %w[status] ]
    items = labels.map.with_index do |headings, index|
      parts = headings.map.with_index do |heading, part|
        { part_index: part, headings: [ heading ], rewrite: "", ambiguities: [], candidates: [] }
      end
      { source_index: index, parts: parts }
    end
    content = [ { type: "output_text", text: { items: items }.to_json } ]
    payload = { status: "completed", output: [ { type: "message", role: "assistant", content: content } ] }
    Net::HTTPOK.new("1.1", "200", "OK").tap { |reply| allow(reply).to receive(:body).and_return(payload.to_json) }
  end
end
