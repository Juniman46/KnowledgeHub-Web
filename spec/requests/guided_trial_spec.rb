require "rails_helper"

RSpec.describe "体験チームの記録から検索・完結を試す", type: :request do
  let(:user) { create(:user, email_verified_at: Time.current) }
  let(:trial) { PersonalTrial.start!(user) }
  let(:member) { trial.memberships.find_by!(user: user) }
  let(:practice) { trial.trial_sample("elephant") }

  before do
    %w[設備・備品 お客様対応].each { |name| Category.find_or_create_by!(team_id: nil, name: name) }
    post session_path, params: { email: user.email, password: user.password }
  end

  it "通常のキーワード検索と種類で絞り込み、例から絞り込みを解除できる" do
    get team_records_path(trial)
    expect(page.css(".record-card").count).to eq(9)
    expect(page.at_css(".record-card img")["alt"]).to eq("スタジオの入り口に飾った、白い鉢のモンステラ")
    expect(page.at_css(".guided-trial-challenge")).to be_present

    get team_records_path(trial), params: { q: "リング", kind: "open" }
    expect(page.css(".record-card")).to be_empty
    expect(page.at_css(".guided-trial-count").text).to eq("0件")
    expect(page.at_css(".guided-trial-challenge")).to be_nil
    follow_link("リフォーマー")
    machine = trial.trial_sample("machine")
    expect(page.at_css("#record_#{machine.id}")).to be_present
    follow_link(machine.title)
    expect(page.at_css("textarea[name='reply[body]']")).to be_present
    expect(link("チームの記録に戻る")["href"]).to end_with("#record_#{machine.id}")
  end

  it "リングの保存済み原文を比較し、練習用の相談を開く" do
    get team_records_path(trial), params: { q: "腰の変化" }
    expect(page.css(".record-card")).to be_empty
    expect do
      get team_records_path(trial), params: { q: "リング" }
    end.not_to change(RecordEntry, :count)
    expect(page.css(".record-card").count).to eq(2)
    ring_card = page.at_css(".record-card")
    expect(ring_card.at_css("h2").text).to include("棚のリング")
    expect(ring_card.at_css(".record-summary").text).to include("青いテープの2個は隣のクラス専用です。")
    expect(ring_card.at_css(".guided-trial-example").text).to include("ミナ", "Candy", "ナオ", "ユイ（対応メモ）")

    follow_link("相談を完結してみる")
    expect(page.at_css("h1").text.strip).to eq("練習用の相談")
    expect(page.at_css("#outcome_body").text.strip).to be_empty
    expect(response.body).to include("横から見てほしかったら声かけて〜！")
  end

  it "練習用の結果を一度保存し、実際の検索で見つける" do
    get new_team_record_outcome_path(trial, practice)
    submit = outcome_form
    post_outcome(submit, "　")
    expect(response).to have_http_status(:unprocessable_content)
    expect(page.at_css("#outcome-error").text).to include("対応結果を入力")
    expect(practice.reload).not_to be_completed

    answer = TrialSamples.practice(:example_answer)
    expect { 2.times { post_outcome(submit, answer) } }.to change(RecordEntry, :count).by(1)
    follow_redirect!
    expect(response.body).to include("相談がチームの知識になりました！", answer, practice.outcome_entry.published_at.iso8601)
    follow_link("残した記録を探してみる")
    expect(page.at_css("#q")["value"]).to eq("腰の変化")
    expect(page.at_css(".record-card mark").text).to eq("腰の変化")
    expect(page.css(".record-card").count).to eq(1)
    expect(response.body).to include("あなたの記録が見つかりました！")
    follow_link("検索を解除")
    expect(page.at_css(".guided-trial-challenge")).to be_nil
    expect(response.body).not_to include("あなたの記録が見つかりました！")
  end

  it "新しい相談と返信例を分け、完結後も投稿した相談に戻る" do
    authored = new_consultation("試した結果を相談したい")
    get team_record_path(trial, authored)
    expect(response.body).to include("架空のメンバーから新しい返信は届きません。")
    expect(page.at_css(".guided-trial-manual")["open"]).to be_nil
    follow_link("返信が届いた例を見る")
    expect(link("投稿した相談に戻る")["href"]).to eq(team_record_path(trial, authored))
    post_outcome(outcome_form, "横から見てもらったら、動きの違いに気づけました！")
    follow_redirect!
    expect(response.body).to include("相談がチームの知識になりました！")
    follow_link("投稿した相談に戻る")
    expect(authored.reload.status).to eq("open")
    expect(authored.replies).to be_empty
    expect(authored.original_entry.latest_version.body).to eq("試した結果を相談したい")
    follow_link("完結した例を見る")
    follow_link("残した記録を探してみる")
    expect(page.at_css("#q")["value"]).to eq("横から見てもらったら")
  end

  it "記号や絵文字を文字どおりに検索し、本文をHTMLとして表示しない" do
    own = new_consultation("入力した記号を扱う相談")
    other = new_consultation("共有の記号を扱う相談")
    answer = "%_👩‍🏫<b>短い文</b>、続きです"
    [ own, other ].each do |record|
      expect(record.complete_consultation!(membership: member, body: answer)).to eq(:completed)
    end
    get team_records_path(trial), params: { find_record: own.id }
    expect(page.css(".record-card").count).to eq(2)
    expect(page.at_css("#record_#{own.id} mark").text).to start_with("%_👩‍🏫<b>")
    expect(page.css(".record-card mark b")).to be_empty
    expect(response.body).to include("あなたの記録が見つかりました！")
    get team_records_path(trial), params: { find_record: own.id, q: "無関係" }
    expect(response.body).not_to include("あなたの記録が見つかりました！")
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def link(text)
    page.css("a").find { |element| element.text.strip == text }
  end

  def follow_link(text)
    get link(text)["href"]
  end

  def outcome_form
    form = page.at_css("#outcome_body").ancestors("form").first
    [ form["action"], form.at_css("input[name='outcome[reply_review]']")["value"] ]
  end

  def post_outcome(submit, text)
    path, review = submit
    post path, params: { outcome: { body: text, reply_review: review } }
  end

  def new_consultation(body)
    ConsultationForm.new(category_id: Category.find_by!(team_id: nil, name: "設備・備品").id,
                         submission_key: SecureRandom.uuid, title: body, body: body).save!(member)
  end
end
