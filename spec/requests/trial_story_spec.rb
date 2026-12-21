require "rails_helper"

RSpec.describe "体験で会話を読み、相談者として経験を残す", type: :request do
  let(:user) { create(:user, email_verified_at: Time.current) }
  let(:trial) { PersonalTrial.start!(user) }
  let(:practice) { trial.trial_sample("elephant") }
  let(:rings) { trial.trial_sample("rings") }

  before do
    %w[設備・備品 お客様対応].each { |name| Category.find_or_create_by!(team_id: nil, name:) }
    post session_path, params: { email: user.email, password: user.password }
  end

  it "一覧と詳細で即答と、原文から順番に開く比較を提供する" do
    [ team_records_path(trial, q: "リング"), team_record_path(trial, rings, q: "リング") ].each do |path|
      expect { get path }.not_to change(RecordEntry, :count)
      expect(response.body).to include("青いテープの2個は隣のクラス専用です。", "残りの6個と受付の予備1個で、7個そろいました。")
      comparison = page.at_css(".guided-trial-example")
      expect(comparison["open"]).to be_nil
      expect(comparison.css(".guided-trial-sources strong").map(&:text)).to eq(%w[ミナ Candy ナオ ユイ])
      expect(comparison.at_css(".guided-trial-source-memo .record-entry-meta").text).to include("相談者・対応メモ")
      expect(comparison.at_css(".guided-trial-sources mark")).to be_present
      expect(comparison.text).not_to include("第1版")
      arrangement = comparison.at_css(".guided-trial-arrangement")
      expect(arrangement["open"]).to be_nil
      expect(arrangement.at_css("h3").text).to eq("【結果】")
      expect(arrangement.text).to include("黄色い部分は、AIが記録をまとめるときに参考にしたところです。")
      expect(arrangement.at_css(".guided-trial-compare-actions a").text).to eq("元のやりとりと見比べる")
      expect(arrangement.at_css(".record-supplements")["open"]).to be_nil
    end
  end

  it "一覧と直接開いた詳細で答えを説明し、比較のあとに『整う』と呼ぶ" do
    [ team_records_path(trial, q: "リング"), team_record_path(trial, rings) ].each do |path|
      get path
      summary = page.at_css(".guided-trial-summary")
      intro = summary.at_css(".guided-trial-ring-intro")
      expect(intro.next_element).to eq(summary.at_css(".guided-trial-example"))
      copy = [ "実は、この答え。", "仲間のいろんな声をもとに、AIがわかりやすい文章に整えています。" ]
      note = "体験用の保存済み要約です。入力内容は外部AIに送信しません。"
      expect(intro.css("[data-trial-line]").map(&:text)).to eq(copy)
      expect(summary.css(".guided-trial-example-note").map(&:text)).to eq([ note ])
      expect(summary.at_css('[aria-current="step"]').text).to eq("② まとめる")
      definition = summary.at_css(".record-supplements").next_element
      expect(definition.text).to eq("これが、ナレハブの『整う』です。")
      expect(summary.text).not_to include("先ほどあなたが", "AIがお手伝いします")
    end
  end

  it "練習の原文と返信、翌日の案内、空の結果欄を操作順に表示する" do
    get new_team_record_outcome_path(trial, practice)
    expect(page.at_css("h1").text.strip).to eq("練習用の相談")
    expect(page.at_css(".guided-trial-scene").text).to include(practice.original_entry.displayed_version.body)
    expect(page.css(".record-replies strong").map(&:text)).to eq(%w[ミナ Candy])
    expect(response.body).not_to include("第1版")
    form = page.at_css("#outcome_body").ancestors("form").first
    controls = form.css("label[for='outcome_body'], #outcome-hint, [data-trial-answer-target], input[type='submit']")
    expect(controls.map(&:name)).to eq(%w[label div button p textarea input])
    expect(form.at_css(".trial-answer-status")["role"]).to eq("status")
    expect(page.at_css("#outcome_body").text).to be_blank
  end

  it "比較から完結すると通常通知と重ねずに一度祝福し、既存操作を折りたたむ" do
    get team_record_path(trial, rings)
    link = page.css(".guided-trial-arrangement a").find { |item| item.text == "仲間からの返信を見る" }
    get link["href"]
    complete_practice("ミナさんの声かけで、こしのへんかに気づいてもらえました。")
    expect(page.css("[role='status'] h2").map(&:text)).to contain_exactly("✨ あなたの経験が、チームの知識になりました！")
    expect(response.body).to include("あなたの体験記録", "こしのへんか")
    expect(page.at_css(".guided-trial-story-lines").text).to eq("さっきは、ユイさんの記録があなたを助けました。")
    expect(response.body).not_to include("対応結果を記録し、相談を完結しました。")
    expect(page.at_css(".record-outcome .record-helpful")).to be_nil
    actions = page.at_css(".guided-trial-practice-options")
    expect(actions["open"]).to be_nil
    expect(actions.text).to include("この投稿を訂正する", "やり取りの履歴", "自分の経験を追記する", "この相談を取り下げる")

    get team_record_path(trial, practice)
    expect(page.at_css(".guided-trial-saved-heading")).to be_nil
    expect(response.body).to include("あなたが残した結果")
    expect(page.at_css(".guided-trial-story-lines").text).to eq("さっきは、ユイさんの記録があなたを助けました。")
  end

  it "練習へ直接移動した場合は比較を読んだことにせず、保存エラーなら追加欄を隠さない" do
    get new_team_record_outcome_path(trial, practice)
    complete_practice("直接来て読みました。")
    expect(page.at_css('[data-trial-line="handoff-yui"]')).to be_nil
    addendum_form = page.at_css(".guided-trial-practice-options .record-addenda form")
    key = addendum_form.at_css("input[name='addendum[submission_key]']")["value"]
    post addendum_form["action"], params: { addendum: { body: "　", submission_key: key } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(page.at_css(".guided-trial-practice-options[open] .record-addenda[open] textarea")).to be_present
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def complete_practice(body)
    form = page.at_css("#outcome_body").ancestors("form").first
    review = form.at_css("input[name='outcome[reply_review]']")["value"]
    post form["action"], params: { outcome: { body:, reply_review: review } }
    expect(response).to have_http_status(:see_other)
    follow_redirect!
  end
end
