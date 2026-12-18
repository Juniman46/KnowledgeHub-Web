require "rails_helper"

RSpec.describe "相談の「整う」前に追記する今回の対応・結果", type: :request do
  let(:team) { Team.create!(name: "設備点検チーム") }
  let(:password) { "demo-result-input-91" }
  let(:owner) { join("ユイ") }
  let(:member) { join("ミナ") }
  let(:category) { Category.find_or_create_by!(name: "設備・備品") }
  let(:record) do
    ConsultationForm.new(category_id: category.id, title: "設備の相談", body: "受付の時計が止まりました。",
                         submission_key: SecureRandom.uuid).save!(owner)
  end
  let(:reply) { "予備の電池は受付にあります。" }
  let!(:version) { RecordEntry.publish!(record: record, membership: member, kind: "reply", body: reply).latest_version }
  let(:adapter) { double("固定応答") }
  let(:manual) { "別の手入力用の下書きです。" }
  let(:input) { "時計の時刻を合わせた。" }
  let(:rewritten) { "時計の時刻を合わせました。" }
  let(:fields) do
    { source_version_ids: [ version.id ], body: manual, result_input: input,
      reply_review: value("outcome[reply_review]") }
  end

  before do
    allow(TextPolisher).to receive(:available_for?).with(owner, consultation: true).and_return(true)
    allow(TextPolisher).to receive(:adapter).and_return(adapter)
    post session_path, params: { email: owner.user.email, password: password }
    expect(response).to redirect_to(account_path)
    get new_team_record_outcome_path(team, record)
  end

  it "発言を選んでから「整う」を押すまでに任意で追記でき、確認のない掲載案には整えた文を先頭に表示する" do
    form = page.at_css("form[action='#{team_record_outcome_path(team, record)}']")
    items = form.css("input[type=checkbox][name='outcome[source_version_ids][]']",
                     "textarea[name='outcome[result_input]']", "button.studio-polish")
    expect(items.map(&:name)).to eq(%w[input textarea button])
    expect(items[1]["required"]).to be_nil
    expect(form.text).to include("今回の対応・結果")
    polish
    expect_proposal(rewritten)
    expect(textarea("outcome[result_input]")).to eq(input)
    expect(textarea("outcome[body]")).to eq(manual)
    expect(record.reload.outcome_entry).to be_nil
  end

  it "追記の要約をそのまま採用・再送すると記録者名を先頭に置き、選んだ発言の版と採用文を保つ" do
    polish
    adoption = final_fields
    2.times do
      post team_record_outcome_path(team, record), params: { outcome: adoption }
      expect(response).to have_http_status(:see_other)
    end

    entry = record.reload.record_entries.where(kind: "outcome").sole
    expect(entry.entry_versions.sole.body).to eq("【結果】\nユイさんの記録によると、#{rewritten}\n\n【補足】\nミナさんによると、#{reply}")
    expect(entry.outcome_sources.sole).to have_attributes(source_version_id: version.id, speaker_name: "ミナ",
                                                          adopted_text: reply)
    expect(record.progress_notes).to be_empty
  end

  context "追記だけが曖昧なとき" do
    let(:input) { "電池を入れ直したら時計が動きました。" }

    it "返信者と区別して記録者に質問し、再送せず回答を組み込む" do
      polish(flags: %w[battery])
      expect(page.at_css(".polish-excerpt").text).to include("ユイ", input)
      expect(value("outcome[result_input]")).to eq(input)
      expect(page.at_css("input[name='answers[1_0_battery]'][value='same']")).to be_present
      resolve(fields)
      expect(response).to have_http_status(:ok)
      expect_proposal("同じ電池を入れ直したら時計が動きました。")
      expect(record.reload.outcome_entry).to be_nil
    end

    it "確認中に追記を差し替えると以前の回答を使えない" do
      polish(flags: %w[battery])
      resolve(fields.merge(result_input: "別の時計を修理しました。"))
      expect_rejected
    end
  end

  [ nil, "別の結果です。" ].each do |change|
    it "掲載案の確認中に追記を#{change ? '変更' : '削除'}したら再生成を求める" do
      polish
      adopt(final_fields.merge(result_input: change))
      expect_rejected
    end
  end

  { "削除し" => nil, "空白に変更し" => "　", "書き換え" => "時計の時刻を調整しました。" }.each do |action, change|
    it "追記の要約を#{action}ても確定できず、元の追記と発言を保持する" do
      polish
      adopt(final_fields.merge(proposed_result: change))
      expect_rejected
      expect(textarea("outcome[result_input]")).to eq(input)
      selected = page.css("input[name='outcome[source_version_ids][]'][checked]")
      expect(selected.map { |field| field["value"] }).to eq([ version.id.to_s ])
      expect(page.text).to include(reply)
    end
  end

  it "追記の要約を書き換えたら再生成の送信前に拒否する" do
    polish
    preview(final_fields.except(:adopt).merge(proposed_result: "時計を交換しました。"))
    expect_rejected
  end

  it "送信時の改行の違いを正規化し、元の入力を変えずに採用できる" do
    multiline = "時計の時刻を合わせた。\n動作を確認した。"
    expect(adapter).to receive(:call).once.with(texts: [ reply, multiline ]).and_return([ reply, multiline ])
    preview(fields.merge(result_input: multiline.gsub("\n", "\r\n")))
    expect(response).to have_http_status(:ok)
    adopt(final_fields.merge(result_input: multiline, proposed_result: multiline.gsub("\n", "\r\n")))
    expect(response).to have_http_status(:see_other)
    expected = "【現状】\nユイさんの記録によると、時計の時刻を合わせた。 動作を確認した。\n\n【補足】\nミナさんによると、#{reply}"
    expect(record.reload.outcome_entry.published_version.body).to eq(expected)
  end

  it "空白だけの追記は送信対象にせず、確認後の新規追記も保存しない" do
    expect(adapter).to receive(:call).once.with(texts: [ reply ]).and_return([ reply ])
    preview(fields.merge(result_input: " 　"))
    expect(preview_paragraphs).to eq([ "【現状】\nミナさんによると、#{reply}" ])
    expect(page.css("[name='outcome[proposed_result]']")).to be_empty
    adopt(final_fields.except(:proposed_result))
    expect_rejected
  end

  it "相談本文、選択した発言、追記の合計が上限ちょうどなら送信できる" do
    limit = record.original_entry.displayed_version.body.length + reply.length + input.length
    allow(TextPolisher::Settings).to receive(:max_input_characters).and_return(limit)
    polish
    expect_proposal(rewritten)
  end

  it "相談本文、選択した発言、追記の合計が上限を1文字超えたら送信せず追記を残す" do
    limit = record.original_entry.displayed_version.body.length + reply.length + input.length - 1
    allow(TextPolisher::Settings).to receive(:max_input_characters).and_return(limit)
    expect(adapter).not_to receive(:call)
    preview(fields)
    expect_rejected
    expect(textarea("outcome[result_input]")).to eq(input)
    expect(page.text).to include("合計")
  end

  it "追記だけで発言を選んでいなければ送信せず追記を保持する" do
    expect(adapter).not_to receive(:call)
    preview(fields.merge(source_version_ids: []))
    expect_rejected
    expect(textarea("outcome[result_input]")).to eq(input)
  end

  it "原文利用では追記を送らず、選択した発言だけを採用する" do
    expect(adapter).not_to receive(:call)
    preview(fields.merge(use_sources: "1"))
    expect(response).to have_http_status(:ok)
    adopt(final_fields.except(:proposed_result))
    expect(response).to have_http_status(:see_other)
    expect(record.reload.outcome_entry.latest_version.body).to eq("ミナ（仲間の返信）\n#{reply}")
  end

  it "追記変更後の再生成に失敗しても変更後の入力と直前のAI要約を残し、古い案は採用させない" do
    polish
    new_input = "時計を別室に移しました。"
    expect(adapter).to receive(:call).once.with(texts: [ reply, new_input ]).and_raise(Timeout::Error)
    preview(final_fields.except(:adopt).merge(result_input: new_input))
    expect_rejected
    expect(textarea("outcome[result_input]")).to eq(new_input)
    expect(page.text).to include("直前のAI要約", "【結果】\nユイさんの記録によると、#{rewritten}\n\n【補足】\nミナさんによると、#{reply}")
    expect(page.css("button[name='outcome[adopt]']")).to be_empty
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

  def textarea(name)
    page.at_css("textarea[name='#{name}']").text.strip
  end

  def plan_for(flags)
    original = { part_index: 0, headings: %w[found], rewrite: "", ambiguities: [], candidates: [] }
    result = original.merge(headings: %w[tried], rewrite: rewritten, ambiguities: flags)
    TextPolisher::SectionPlan.new([ { source_index: 0, parts: [ original ] },
                                    { source_index: 1, parts: [ result ] } ])
  end

  def polish(flags: [])
    expect(adapter).to receive(:call).once.with(texts: [ reply, input ]).and_return(plan_for(flags))
    preview(fields)
    expect(response).to have_http_status(:ok)
  end

  def preview(selection)
    post preview_team_record_outcome_path(team, record), params: { outcome: selection }
  end

  def resolve(selection)
    post resolve_team_record_outcome_path(team, record), params: {
      outcome: selection, review_token: value("review_token"), answers: { "1_0_battery" => "same" }
    }
  end

  def final_fields
    fields.merge(preview_token: value("outcome[preview_token]"), proposed_result: rewritten, proposed_texts: [ reply ],
                 adopt: "1")
  end

  def adopt(selection)
    post team_record_outcome_path(team, record), params: { outcome: selection }
  end

  def readonly_textarea(name)
    page.at_css("details textarea[name='#{name}'][readonly]").text.strip
  end

  def preview_paragraphs
    page.css(".completion-preview > p").map { |node| node.text.strip }
  end

  def expect_proposal(result)
    expect(readonly_textarea("outcome[proposed_result]")).to eq(result)
    expect(readonly_textarea("outcome[proposed_texts][]")).to eq(reply)
    expect(preview_paragraphs).to eq([ "【結果】\nユイさんの記録によると、#{result}\n\n【補足】\nミナさんによると、#{reply}" ])
  end

  def expect_rejected
    expect(response).to have_http_status(:unprocessable_content)
    expect(record.reload.outcome_entry).to be_nil
    expect(record.progress_notes).to be_empty
  end
end
