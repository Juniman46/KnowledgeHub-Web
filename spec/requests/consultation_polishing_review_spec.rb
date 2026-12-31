require "rails_helper"

RSpec.describe "掲載する対応結果を再確認して相談を完結する", type: :request do
  let(:team) { Team.create!(name: "設備担当") }
  let(:password) { "review-polishing-password" }
  let(:owner) { join("ユイ") }
  let(:colleague) { join("ミナ") }
  let(:category) { Category.find_or_create_by!(name: "設備・備品") }
  let(:record) do
    ConsultationForm.new(category_id: category.id, title: "受付機器について", body: "受付機器が停止しました。",
                         submission_key: SecureRandom.uuid).save!(owner)
  end
  let!(:reply) { publish(colleague, "reply", "予備があります。確認してください。") }
  let!(:memo) { publish(owner, "progress", "交換窓口からの返事を待っています。") }
  let(:selected) { [ reply.latest_version, memo.latest_version ] }
  let(:originals) { selected.map(&:body) }
  let(:fixed_proposal) { [ originals.first.sub("。", "。\n"), originals.last ] }
  let(:summary) { "【現状】\nユイさんの対応メモによると、交換窓口からの返事を待っています。\n\n【補足】\nミナさんによると、予備があります。 確認してください。" }
  let(:adapter) { spy("文章を整える固定応答") }
  let(:polishing_available) { true }
  let(:manual) { "手入力欄に残っていた途中の下書きです。" }
  let(:tampered) { [ "受付に予備が一つあります。", "交換窓口に連絡し、返事を待っています。" ] }

  before do
    allow(TextPolisher).to receive(:available_for?).with(owner, consultation: true).and_return(polishing_available)
    allow(TextPolisher).to receive(:adapter).and_return(adapter)
    allow(adapter).to receive(:call).with(texts: originals).and_return(fixed_proposal)
    post session_path, params: { email: owner.user.email, password: password }
    expect(response).to redirect_to(account_path)
    get new_team_record_outcome_path(team, record)
  end

  it "新着返信の確認後も手入力欄に切り替わらず、AI要約の版と署名をそのまま保存する" do
    preview("整う")
    expect(page.at_css(".completion-manual-switch")).to be_nil
    other = publish(colleague, "reply", "新しい返信です。")
    submit_button("掲載案を採用して相談を完結する")

    expect_reply_review(other)
    expect(values("outcome[proposed_texts][]")).to eq(fixed_proposal)
    expect(button("このまま完結する")).to be_nil
    submit_button("掲載案を採用してこのまま完結する")

    expect_saved(fixed_proposal)
    expect(adapter).to have_received(:call).once
  end

  %w[仲間の返信 自分の対応メモ].each_with_index do |source, index|
    it "#{source}の要約を書き換えてもそのまま確定できない" do
      preview("整う")
      changed = fixed_proposal.dup
      changed[index] = tampered[index]
      submit_button("掲載案を採用して相談を完結する", proposed_texts: changed)

      expect(response).to have_http_status(:unprocessable_content)
      expect_no_saved_outcome
      expect(adapter).to have_received(:call).once
    end
  end

  it "発言ごとの要約を入れ替えたら再生成前に拒否して追加送信しない" do
    preview("整う")
    submit_button("整う", proposed_texts: fixed_proposal.reverse)

    expect(response).to have_http_status(:unprocessable_content)
    expect_no_saved_outcome
    expect(adapter).to have_received(:call).once
  end

  context "外部送信が無効の場合" do
    let(:polishing_available) { false }

    it "原文を確認している間も手入力の下書きと確定ボタンを表示しておく" do
      preview("選んだ原文を使う")
      manual_section = page.at_css("details.completion-manual[open]")
      expect(manual_section.at_css("textarea[name='outcome[body]']").text.strip).to eq(manual)
      expect(manual_section.at_css("input[type=submit]")["value"]).to eq("手入力した対応結果で完結する")
      expect(adapter).not_to have_received(:call)
    end

    it "手入力の下書きを残して原文に戻っても、選んだ原文だけを保存する" do
      preview("選んだ原文を使う")
      expect(page.at_css("details.completion-manual[open] > .completion-manual-switch").text)
        .to include("手入力を閉じて原文の確認に戻る")
      expect_no_saved_outcome
      submit_button("選んだ原文で相談を完結する")

      expect_saved(originals, originals: true)
      expect(adapter).not_to have_received(:call)
    end

    it "選んだ原文を新着返信の確認後に版と署名を保持して保存する" do
      expect(button("整う").ancestors("form")).to be_empty
      expect(button("整う").key?("disabled")).to be(true)
      preview("選んだ原文を使う", body: "")
      expect(page.at_css("details.completion-manual:not([open]) > .completion-manual-switch")).to be_present
      expect(button("整う")).to be_nil
      other = publish(colleague, "reply", "追加の返信です。")
      submit_button("選んだ原文で相談を完結する")

      expect_reply_review(other, draft: "")
      expect(page.at_css("details.completion-manual[open] > .completion-manual-switch")).to be_present
      expect(values("outcome[proposed_texts][]")).to eq(originals)
      expect(button("このまま完結する")).to be_nil
      submit_button("選んだ原文でこのまま完結する")

      expect_saved(originals, originals: true)
      expect(adapter).not_to have_received(:call)
    end
  end

  it "選択済みの返信自体が訂正された場合は控えを示し、古い版の採用操作を出さない" do
    preview("整う")
    reply.correct_body!(member: colleague, body: "訂正後の返信です。", base_version: 1)
    submit_button("掲載案を採用して相談を完結する")

    expect(response).to have_http_status(:conflict)
    expect(page.text).to include("訂正後の返信です。", "直前のAI要約", summary)
    expect(button("掲載案を採用してこのまま完結する")).to be_nil
    expect(button("このまま完結する")).to be_nil
    retry_stale_proposal

    expect(response).to have_http_status(:unprocessable_content)
    expect_no_saved_outcome
  end

  it "生成成功後も選んだ原文に切り替えられ、追加送信せずに原文を保存する" do
    preview("整う", body: "")
    expect(values("outcome[proposed_texts][]").first).not_to eq(originals.first)
    submit_button("選んだ原文を使う")

    expect(response).to have_http_status(:ok)
    expect(values("outcome[proposed_texts][]")).to eq(originals)
    expect(values("outcome[body]")).to eq([ "" ])
    submit_button("選んだ原文で相談を完結する", proposed_texts: tampered)

    expect_saved(originals, originals: true)
    expect(adapter).to have_received(:call).once
  end

  it "明示して手入力の結果を確定した場合は採用元を保存しない" do
    preview("整う")
    submit_button("手入力した対応結果で完結する", proposed_texts: tampered)

    expect(response).to have_http_status(:see_other)
    entry = record.reload.outcome_entry
    expect(entry.published_version.body).to eq(manual)
    expect(entry.outcome_sources).to be_empty
  end

  {
    "タイムアウト" => Timeout::Error,
    "429" => TextPolisher::QuotaExceeded,
    "通信失敗" => IOError,
    "不正な応答" => TextPolisher::Error
  }.each do |label, failure|
    it "再生成時の#{label}でも直前のAI要約を再利用できる" do
      preview("整う")
      # An invalid fixed result is rejected by TextPolisher after its other response checks.
      configure_regeneration_failure(failure)
      submit_button("整う")

      expect(response).to have_http_status(:unprocessable_content)
      expect(values("outcome[proposed_texts][]")).to eq(fixed_proposal)
      expect(values("outcome[body]")).to eq([ manual ])
      expect(checked_source_ids).to eq(selected.map { |version| version.id.to_s })
      submit_button("掲載案を採用して相談を完結する")

      expect_saved(fixed_proposal)
      expect(adapter).to have_received(:call).twice
    end
  end

  it "再生成時に元の返信が訂正されていたら送信せず、前のAI要約は確定できない控えとして残す" do
    preview("整う")
    reply.correct_body!(member: colleague, body: "訂正後の返信です。", base_version: 1)
    submit_button("整う")

    expect(response).to have_http_status(:unprocessable_content)
    expect(page.text).to include("直前のAI要約", summary, "最新の発言を選び直して")
    expect(values("outcome[body]")).to eq([ manual ])
    expect(button("掲載案を採用して相談を完結する")).to be_nil
    expect_no_saved_outcome
    expect(adapter).to have_received(:call).once
  end

  it "選び直した発言の生成に失敗しても選択を保ち、再試行ではその発言だけを送る" do
    previous, current = selected
    preview("選んだ原文を使う", versions: [ previous ])
    fail_regeneration([ current ])

    expect(checked_source_ids).to eq([ current.id.to_s ])
    expect_previous_copy([ previous.body ], heading: "選んだ原文の控え")
    retry_stale_proposal(versions: [ current ], texts: [ previous.body ])
    expect(response).to have_http_status(:unprocessable_content)
    expect(checked_source_ids).to eq([ current.id.to_s ])
    expect_no_saved_outcome

    allow(adapter).to receive(:call).with(texts: [ current.body ]).and_return([ current.body ])
    submit_button("整う")

    expect(response).to have_http_status(:ok)
    expect(values("outcome[proposed_texts][]")).to eq([ current.body ])
    expect(adapter).to have_received(:call).with(texts: [ current.body ]).twice
    expect(adapter).to have_received(:call).twice
  end

  it "全選択を解除して原文確認した場合に、以前の選択を復活させない" do
    previous = selected.first
    preview("選んだ原文を使う", versions: [ previous ])
    submit_button("選んだ原文を使う", source_version_ids: [])

    expect(response).to have_http_status(:unprocessable_content)
    expect(checked_source_ids).to be_empty
    expect(page.text).to include("使いたい対応メモか返信を選んでください。")
    expect_previous_copy([ previous.body ], heading: "選んだ原文の控え")
    expect(adapter).not_to have_received(:call)
  end

  {
    "追加" => [ [ 0 ], [ 0, 1 ] ],
    "一部解除" => [ [ 0, 1 ], [ 0 ] ]
  }.each do |change, (previous_indices, current_indices)|
    it "選択の#{change}後に生成に失敗しても、変更後の選択と直前のAI要約を保持する" do
      previous = selected.values_at(*previous_indices)
      current = selected.values_at(*current_indices)
      original_texts = previous.map(&:body)
      previous_texts = fixed_proposal.values_at(*previous_indices)
      allow(adapter).to receive(:call).with(texts: original_texts).and_return(previous_texts)
      preview("整う", versions: previous)
      fail_regeneration(current)

      expect(checked_source_ids).to eq(current.map { |version| version.id.to_s })
      expect(values("outcome[body]")).to eq([ manual ])
      expect_previous_copy(previous_texts.map { |text| text.tr("\n", " ") }, heading: "直前のAI要約")
      expect(adapter).to have_received(:call).with(texts: current.map(&:body)).once
    end
  end

  def join(name)
    user = create(:user, display_name: name, password: password, email_verified_at: Time.current)
    team.memberships.create!(user: user, role: "member", joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end

  def publish(member, kind, body)
    RecordEntry.publish!(record: record, membership: member, kind: kind, body: body)
  end

  def preview(label, body: manual, versions: selected)
    submit_button(label, body: body, source_version_ids: versions.map(&:id))
    expect(response).to have_http_status(:ok)
  end

  def fail_regeneration(versions)
    allow(adapter).to receive(:call).with(texts: versions.map(&:body)).and_raise(Timeout::Error)
    submit_button("整う", source_version_ids: versions.map(&:id))
    expect(response).to have_http_status(:unprocessable_content)
  end

  def expect_previous_copy(texts, heading:)
    expect(page.text).to include(heading, *texts)
    expect(page.at_css("button[name='outcome[adopt]']")).to be_nil
  end

  def expect_reply_review(added_reply, draft: manual)
    expect(response).to have_http_status(:conflict)
    expect(page.text).to include(added_reply.latest_version.body, "最新の内容を読んで")
    expect(values("outcome[body]")).to eq([ draft ])
    expect_no_saved_outcome
  end

  def expect_no_saved_outcome
    expect(record.reload.outcome_entry).to be_nil
    expect(OutcomeSource.count).to be_zero
  end

  def expect_saved(texts, originals: false)
    expect(response).to have_http_status(:see_other)
    entry = record.reload.outcome_entry
    expect_published_body(entry, texts, originals: originals)
    expect_published_sources(entry, texts)
    expect(record.record_entries.where(kind: "outcome").count).to eq(1)
  end

  def expect_published_body(entry, texts, originals:)
    expected = if originals
                 "ミナ（仲間の返信）\n#{texts.first}\n\nユイ（対応メモ）\n#{texts.last}"
               else
                 summary
               end
    expect(entry.published_version.body).to eq(expected)
  end

  def expect_published_sources(entry, texts)
    sources = entry.outcome_sources.order(:position)
    expect(sources.pluck(:position, :source_version_id, :speaker_name, :adopted_text))
      .to eq([ 0, 1 ].zip(selected.map(&:id), %w[ミナ ユイ], texts))
  end

  def configure_regeneration_failure(failure)
    if failure == TextPolisher::Error
      allow(adapter).to receive(:call).and_return([ "発言の本文を書き換えた不正な掲載案。" ])
    else
      allow(adapter).to receive(:call).and_raise(failure)
    end
  end

  def retry_stale_proposal(versions: selected, texts: fixed_proposal)
    token = page.at_css("input[name='outcome[preview_token]']")["value"]
    review = page.at_css("input[name='outcome[reply_review]']")["value"]
    post team_record_outcome_path(team, record), params: {
      outcome: { body: manual, source_version_ids: versions.map(&:id), reply_review: review,
                 adopt: "1", preview_token: token, proposed_texts: texts }
    }
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def button(label)
    page.css("button, input[type='submit']").find do |node|
      caption = node.name == "input" ? node["value"] : node.text.strip
      caption == label
    end
  end

  def values(name)
    page.css("textarea[name='#{name}']").map { |field| field.text.delete_prefix("\n") }
  end

  def checked_source_ids
    page.css("input[name='outcome[source_version_ids][]'][checked]").map { |field| field["value"] }
  end

  def submit_button(label, overrides = {})
    action = button(label)
    expect(action).to be_present
    form = action.ancestors("form").first
    params = submission_params(form, action)
    params.fetch("outcome").merge!(overrides.stringify_keys)
    post(action["formaction"] || form["action"], params: params)
  end

  def submission_params(form, action)
    pairs = form_fields(form)
    pairs << [ action["name"], action["value"] ] if action["name"]
    Rack::Utils.parse_nested_query(URI.encode_www_form(pairs))
  end

  def form_fields(form)
    form.css("textarea[name], input[name]").filter_map do |field|
      next if field["type"] == "submit" || (field["type"] == "checkbox" && !field["checked"])

      value = field.name == "textarea" ? field.text.delete_prefix("\n") : field["value"]
      [ field["name"], value ]
    end
  end
end
