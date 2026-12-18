require "rails_helper"
require "net/http"
require "tmpdir"

RSpec.describe "検証チームに限定した本番の「整う」", type: :request do
  let(:team) { Team.create!(name: "検証用チーム") }
  let(:other_team) { Team.create!(name: "通常チーム") }
  let(:user) { create(:user, email_verified_at: Time.current) }
  let(:member) { join_team(team) }
  let(:other_member) { join_team(other_team) }
  let(:category) { Category.find_or_create_by!(name: "設備・備品") }
  let(:body) { "予備の端末に切り替えました。" }
  let(:consultation_body) { "共有済みの相談の原文" }
  let(:settings) do
    {
      "TEXT_POLISHER_OPENAI_ENABLED" => "1",
      "TEXT_POLISHER_ALLOWED_TEAM_IDS" => team.id.to_s,
      "OPENAI_API_KEY" => "fictional-key-for-request-specs",
      "TEXT_POLISHER_DAILY_USER_LIMIT" => nil,
      "TEXT_POLISHER_DAILY_APP_LIMIT" => nil,
      "TEXT_POLISHER_MAX_INPUT_CHARACTERS" => nil
    }
  end
  let(:http) { instance_spy(Net::HTTP) }
  let(:transport) { [] }

  before do
    allow(Rails.env).to receive_messages(production?: true, test?: false)
    allow(ENV).to receive(:[]).and_wrap_original do |read, key|
      settings.fetch(key) { read.call(key) }
    end
    allow(ENV).to receive(:fetch).and_call_original
    %w[TEXT_POLISHER_MAX_INPUT_CHARACTERS TEXT_POLISHER_DAILY_USER_LIMIT TEXT_POLISHER_DAILY_APP_LIMIT].each do |key|
      allow(ENV).to(receive(:fetch).with(key, nil) { settings.fetch(key) })
    end
    allow(Net::HTTP).to receive(:new).with("api.openai.com", 443, nil).and_return(http)
    allow(TextPolisher::DailyQuota).to receive(:reserve!) do
      transport << :reservation
      true
    end
  end

  it "許可チームの直接共有で操作時だけ回数を確保し、送信した本文の掲載案を編集して一件だけ保存する" do
    member
    sign_in
    get share_team_records_path(team)
    expect(polishing_button).not_to be_nil
    expect_no_transport
    stub_openai_response([ body ])
    fields = direct_fields.merge(submission_key: input_value("direct_share[submission_key]"))

    post_direct(fields)
    expect(response).to have_http_status(:ok)
    expect(page.at_css("textarea[name='proposal_body']").text.strip).to eq(body)
    edited = "予備端末に変更しました。"
    post confirm_share_team_records_path(team), params: {
      direct_share: fields, use_proposal: "1", proposal_body: edited, source_token: input_value("source_token")
    }
    confirmation = input_value("confirmation")
    2.times { post publish_share_team_records_path(team), params: { confirmation: confirmation } }
    expect(response).to have_http_status(:see_other)
    record = team.records.sole
    expect(record.original_entry.published_version.body).to eq(body)
    expect(record.outcome_entry.published_version.body).to eq(edited)
    expect(record.outcome_entry.outcome_sources.sole.source_version).to eq(record.original_entry.published_version)
    expect_single_transport
  end

  it "複数指定した検証チームで、相談本文と選択済みの発言だけを送り、発言と版を保存する" do
    record = consultation(other_member)
    selected = publish_version(record, other_member, body)
    publish_version(record, other_member, "一覧だけに残す共有済みメモ")
    settings["TEXT_POLISHER_ALLOWED_TEAM_IDS"] = "#{team.id},#{other_team.id}"
    sign_in
    get new_team_record_outcome_path(other_team, record)
    expect(polishing_button).not_to be_nil
    expect_no_transport
    fields = {
      source_version_ids: [ selected.id ], reply_review: input_value("outcome[reply_review]"), body: "本人の手入力"
    }
    stub_openai_response([ body ], kinds: %w[progress])

    post_outcome(record, fields, group: other_team)
    expect(response).to have_http_status(:ok)
    expect(page.at_css("textarea[name='outcome[proposed_texts][]'][readonly]").text.strip).to eq(body)
    preview_token = input_value("outcome[preview_token]")
    adopted = fields.merge(adopt: "1", preview_token: preview_token, proposed_texts: [ body ])
    2.times { post team_record_outcome_path(other_team, record), params: { outcome: adopted } }
    expect(response).to have_http_status(:see_other)
    source = record.reload.outcome_entry.outcome_sources.sole
    expect(source).to have_attributes(source_version: selected, speaker_name: user.display_name, adopted_text: body)
    expect_single_transport
  end

  it "相談本文、選択したメモと返信、今回の結果だけを送り、要約の差し替えによる再送を拒否する" do
    record = consultation(member)
    colleague = join_team(team, create(:user, display_name: "仲間"))
    memo = publish_version(record, member, body)
    reply = publish_version(record, colleague, "メーカーに連絡してください。", kind: "reply")
    publish_version(record, colleague, "選択していない返信です。", kind: "reply")
    result = "予備端末で受付を再開しました。"
    sign_in
    fields = { source_version_ids: [ memo.id, reply.id ], result_input: result, body: "送らない手入力" }
    stub_openai_response([ body, reply.body, result ], kinds: %w[progress reply result])

    post_outcome(record, fields)
    expect(response).to have_http_status(:ok)
    summaries = page.css("textarea[name='outcome[proposed_texts][]'][readonly]").map { |field| field.text.strip }
    expect(summaries).to eq([ body, reply.body ])
    expect(page.at_css("textarea[name='outcome[proposed_result]'][readonly]").text.strip).to eq(result)
    preview = fields.merge(preview_token: input_value("outcome[preview_token]"),
                           proposed_texts: summaries, proposed_result: result)
    post_outcome(record, preview.merge(proposed_texts: [ body, "メーカーに連絡しました。" ]))
    expect(response).to have_http_status(:unprocessable_content)
    post_outcome(record, preview.merge(proposed_result: "修理が完了しました。"))
    expect(response).to have_http_status(:unprocessable_content)
    expect(record.reload).to have_attributes(status: "open", outcome_entry: nil)
    expect_single_transport
  end

  it "直接共有用の指示がなければ直接共有だけ「整う」を止め、入力した原文で共有できる" do
    with_only_prompt("consultation_v1.txt", "CI_CONSULTATION_ONLY") do
      record = consultation(member)
      publish_version(record, member, body)
      sign_in
      get new_team_record_outcome_path(team, record)
      expect(polishing_button).to be_present
      get share_team_records_path(team)
      expect(polishing_button).to be_nil

      fields = direct_fields.merge(submission_key: input_value("direct_share[submission_key]"))
      post_direct(fields)
      expect(response).to have_http_status(:unprocessable_content)
      expect(page.at_css("textarea[name='direct_share[body]']").text.strip).to eq(body)
      post confirm_share_team_records_path(team), params: { direct_share: fields }
      post publish_share_team_records_path(team), params: { confirmation: input_value("confirmation") }
      expect(response).to have_http_status(:see_other)
      expect(team.records.where(origin: "direct_share").sole.outcome_entry.published_version.body).to eq(body)
      expect_no_transport
    end
  end

  it "相談用の指示がなければ相談だけ「整う」を止め、入力と選択を保ち原文で完結できる" do
    with_only_prompt("direct_share_v1.txt", "CI_DIRECT_ONLY") do
      record = consultation(member)
      selected = publish_version(record, member, body)
      sign_in
      get share_team_records_path(team)
      expect(polishing_button).to be_present
      get new_team_record_outcome_path(team, record)
      expect(polishing_button).to be_nil
      fields = { source_version_ids: [ selected.id ], reply_review: input_value("outcome[reply_review]"),
                 body: "手入力の控え", result_input: "今回の結果" }
      post_outcome(record, fields)
      expect(response).to have_http_status(:unprocessable_content)
      expect(page.text).to include(body, fields[:body], fields[:result_input])
      expect(page.at_css("input[name='outcome[source_version_ids][]'][checked]")["value"]).to eq(selected.id.to_s)
      post_outcome(record, fields.merge(use_sources: "1"))
      token = input_value("outcome[preview_token]")
      adopted = fields.merge(adopt: "1", preview_token: token, proposed_texts: [ body ])
      post team_record_outcome_path(team, record), params: { outcome: adopted }
      expect(response).to have_http_status(:see_other)
      expect(record.reload.outcome_entry.outcome_sources.sole.source_version).to eq(selected)
      expect_no_transport
    end
  end

  it "両チームの所属者でも対象URLが通常チームなら、許可IDを送信内容に加えても拒否する" do
    member
    record = consultation(other_member)
    selected = publish_version(record, other_member, body)
    sign_in
    get share_team_records_path(other_team)
    expect(polishing_button).to be_nil
    get new_team_record_outcome_path(other_team, record)
    expect(polishing_button).to be_nil

    post polish_share_team_records_path(other_team), params: { team_id: team.id, direct_share: direct_fields }
    expect(response).to have_http_status(:unprocessable_content)
    post preview_team_record_outcome_path(other_team, record), params: {
      team_id: team.id, outcome: { source_version_ids: [ selected.id ] }
    }
    expect(response).to have_http_status(:unprocessable_content)
    expect_no_transport
  end

  it "許可リストにない相談でも、選択した原文を使って通常どおりに確定できる" do
    record = consultation(other_member)
    selected = publish_version(record, other_member, body)
    sign_in
    get new_team_record_outcome_path(other_team, record)
    fields = { source_version_ids: [ selected.id ], reply_review: input_value("outcome[reply_review]") }

    post_outcome(record, fields.merge(use_sources: "1"), group: other_team)
    expect(response).to have_http_status(:ok)
    expect(page.at_css("textarea[name='outcome[proposed_texts][]']").text.strip).to eq(body)
    preview_token = input_value("outcome[preview_token]")
    fields.merge!(adopt: "1", originals: "1", preview_token: preview_token, proposed_texts: [ body ])
    post team_record_outcome_path(other_team, record), params: { outcome: fields }
    expect(response).to have_http_status(:see_other)
    expect(record.reload.outcome_entry.outcome_sources.sole.source_version).to eq(selected)
    expect_no_transport
  end

  {
    "有効化フラグなし" => [ "TEXT_POLISHER_OPENAI_ENABLED", nil ],
    "緊急停止フラグ" => %w[TEXT_POLISHER_OPENAI_ENABLED 0],
    "許可リストなし" => [ "TEXT_POLISHER_ALLOWED_TEAM_IDS", nil ],
    "空の許可リスト" => [ "TEXT_POLISHER_ALLOWED_TEAM_IDS", "" ],
    "不正な許可リスト" => %w[TEXT_POLISHER_ALLOWED_TEAM_IDS invalid_team_id],
    "不正なユーザー上限" => %w[TEXT_POLISHER_DAILY_USER_LIMIT 0],
    "不正なアプリ全体上限" => %w[TEXT_POLISHER_DAILY_APP_LIMIT -1],
    "不正な文字数設定" => %w[TEXT_POLISHER_MAX_INPUT_CHARACTERS 0],
    "APIキーなし" => [ "OPENAI_API_KEY", nil ],
    "空のAPIキー" => [ "OPENAI_API_KEY", "" ],
    "不正なAPIキー" => [ "OPENAI_API_KEY", "fictional key with spaces" ]
  }.each do |scenario, (key, value)|
    it "#{scenario}では画面と直接リクエストの両方で無効になる" do
      member
      sign_in
      settings[key] = value == "invalid_team_id" ? "#{team.id},bad-id" : value
      get share_team_records_path(team)
      expect(polishing_button).to be_nil

      post_direct
      expect(response).to have_http_status(:unprocessable_content)
      expect(page.text).to include("原文")
      expect_no_transport
    end
  end

  it "test環境では本番用と同じ設定を入れても送信しない" do
    member
    sign_in
    allow(Rails.env).to receive_messages(production?: false, development?: false, test?: true)

    post_direct
    expect(response).to have_http_status(:unprocessable_content)
    expect_no_transport
  end

  it "未ログインでは許可チームの両送信先からログイン画面へ戻る" do
    record = consultation(member)
    post_direct
    expect(response).to redirect_to(new_session_path)
    post_outcome(record, source_version_ids: [ publish_version(record, member, body).id ])
    expect(response).to redirect_to(new_session_path)
    expect_no_transport
  end

  %w[未所属 別チームにのみ所属].each do |scenario|
    it "#{scenario}の人は許可チームの両送信先を使えない" do
      owner = join_team(team, create(:user, email_verified_at: Time.current))
      record = consultation(owner)
      selected = publish_version(record, owner, body)
      other_member if scenario == "別チームにのみ所属"
      sign_in

      post_direct
      expect(response).to have_http_status(:not_found)
      post_outcome(record, source_version_ids: [ selected.id ])
      expect(response).to have_http_status(:not_found)
      expect_no_transport
    end
  end

  it "別チームの相談IDや発言バージョンIDでは送信できない" do
    record = consultation(member)
    foreign_record = consultation(other_member)
    foreign_source = publish_version(foreign_record, other_member, "別チームの本文")
    sign_in

    post_outcome(foreign_record, source_version_ids: [ foreign_source.id ])
    expect(response).to have_http_status(:not_found)
    post_outcome(record, source_version_ids: [ foreign_source.id ])
    expect(response).to have_http_status(:unprocessable_content)
    expect_no_transport
  end

  it "所属を解除される前に開いた両画面から送信できない" do
    record = consultation(member)
    selected = publish_version(record, member, body)
    sign_in
    get share_team_records_path(team)
    fields = direct_fields.merge(submission_key: input_value("direct_share[submission_key]"))
    get new_team_record_outcome_path(team, record)
    review = input_value("outcome[reply_review]")
    member.update!(left_at: Time.current)

    post_direct(fields)
    expect(response).to have_http_status(:not_found)
    post_outcome(record, source_version_ids: [ selected.id ], reply_review: review)
    expect(response).to have_http_status(:not_found)
    expect_no_transport
  end

  it "本人が在籍中は返信者の送信を拒み、退会後に既存の代理完結権限を適用する" do
    owner = join_team(team, create(:user, email_verified_at: Time.current))
    record = consultation(owner)
    selected = publish_version(record, member, body, kind: "reply")
    sign_in

    post_outcome(record, source_version_ids: [ selected.id ])
    expect(response).to have_http_status(:not_found)
    expect_no_transport
    owner.update!(left_at: Time.current)
    stub_openai_response([ body ], kinds: %w[reply])
    post_outcome(record, source_version_ids: [ selected.id ])
    expect(response).to have_http_status(:ok)
    expect_single_transport
  end

  it "1,999文字の直接共有は確保して本文をそのまま送る" do
    member
    sign_in
    under_limit = "あ" * 1999
    stub_openai_response([ under_limit ])

    post_direct(direct_fields.merge(body: under_limit))

    expect(response).to have_http_status(:ok)
    expect_single_transport
  end

  it "2,000文字の直接共有は送信し、2,001文字のときは原文を切り詰めずに返す" do
    member
    sign_in
    at_limit = "あ" * 2000
    over_limit = "#{at_limit}い"
    stub_openai_response([ at_limit ])
    post_direct(direct_fields.merge(body: at_limit))
    expect(response).to have_http_status(:ok)
    post_direct(direct_fields.merge(body: over_limit))
    expect(response).to have_http_status(:unprocessable_content)
    expect(page.at_css("textarea[name='direct_share[body]']").text.delete_prefix("\n")).to eq(over_limit)
    expect(page.text).to include("2,000文字")
    expect_single_transport
  end

  it "相談本文と選んだ複数発言の合計が2,001文字なら短縮せず、2,000文字なら送信する" do
    record = consultation(member)
    parts = [ "あ" * (1000 - consultation_body.length), "い" * 1000 ]
    at_limit = parts.map { |text| publish_version(record, member, text).id }
    over_limit = publish_version(record, member, "う" * 1001).id
    sign_in
    post_outcome(record, source_version_ids: [ at_limit.first, over_limit ])
    expect(response).to have_http_status(:unprocessable_content)
    expect(page.text).to include("2,000文字", "う" * 1001)
    expect_no_transport

    stub_openai_response(parts, kinds: %w[progress progress])
    post_outcome(record, source_version_ids: at_limit)
    expect(response).to have_http_status(:ok)
    expect_single_transport
  end

  {
    "1日の利用上限" => [ :DailyLimitExceeded, "本日の利用上限" ],
    "回数管理サービスの障害" => [ :Unavailable, "原文" ]
  }.each do |scenario, (error, message)|
    it "#{scenario}ではOpenAIへ送信せず、元の文章で直接共有できる" do
      member
      sign_in
      allow(TextPolisher::DailyQuota).to receive(:reserve!).and_raise(TextPolisher.const_get(error))
      fields = direct_fields

      post_direct(fields)
      expect(response).to have_http_status(:unprocessable_content)
      expect(page.text).to include(message)
      fields[:submission_key] = input_value("direct_share[submission_key]")
      post confirm_share_team_records_path(team), params: { direct_share: fields }
      post publish_share_team_records_path(team), params: { confirmation: input_value("confirmation") }
      expect(response).to have_http_status(:see_other)
      expect(team.records.sole.outcome_entry.published_version.body).to eq(body)
      expect(TextPolisher::DailyQuota).to have_received(:reserve!).with(user_id: user.id).once
      expect(http).not_to have_received(:request)
    end
  end

  it "HTTP 429・タイムアウトの送信試行もそれぞれ計上し、再試行やエラー詳細の表示をしない" do
    member
    sign_in
    allow(http).to receive(:request) do
      transport << :request
      raise Net::ReadTimeout, "fictional provider internals" unless transport.count(:request) == 1

      Net::HTTPTooManyRequests.new("1.1", "429", "Too Many Requests")
    end
    2.times do
      post_direct
      expect(response).to have_http_status(:unprocessable_content)
      expect(page.text).not_to include("fictional provider internals")
      fields = direct_fields.merge(submission_key: input_value("direct_share[submission_key]"))
      post confirm_share_team_records_path(team), params: { direct_share: fields }
      post publish_share_team_records_path(team), params: { confirmation: input_value("confirmation") }
      expect(response).to have_http_status(:see_other)
    end
    expect(team.records.map { |record| record.outcome_entry.published_version.body }).to eq([ body, body ])
    expect(transport).to eq(%i[reservation request reservation request])
    expect(TextPolisher::DailyQuota).to have_received(:reserve!).with(user_id: user.id).twice
  end

  context "相談完結のHTTP 429後" do
    let(:record) { consultation(member) }
    let(:colleague) { join_team(team, create(:user, display_name: "検証用の仲間")) }
    let!(:selected) do
      memo = publish_version(record, member, body)
      reply = publish_version(record, colleague, "訂正前の返信です。", kind: "reply").entry
      expect(reply.correct_body!(member: colleague, body: "販売店に確認してください。", base_version: 1)).to eq(:corrected)
      [ memo, reply.reload.latest_version ]
    end
    let(:originals) { selected.map(&:body) }
    let(:selected_ids) { selected.map(&:id) }
    let(:manual) { "保存前の手入力です。" }
    let(:fields) do
      { source_version_ids: selected_ids, body: manual, reply_review: input_value("outcome[reply_review]") }
    end

    before do
      sign_in
      get new_team_record_outcome_path(team, record)
      error = Net::HTTPTooManyRequests.new("1.1", "429", "Too Many Requests")
      stub_openai_response(originals, kinds: %w[progress reply], response: error)
      post polishing_button["formaction"], params: { outcome: fields }
    end

    it "選んだ原文で相談を完結し、確定を再送しても署名と版を一件だけ保存する" do
      expect(response).to have_http_status(:unprocessable_content)
      expect(page.text).to include("「整う」の利用上限に達しました。入力した原文で保存できます。")
      checked_sources = page.css("input[name='outcome[source_version_ids][]'][checked]")
      expect(checked_sources.map { |box| box["value"] }).to eq(selected_ids.map(&:to_s))
      expect(page.at_css("textarea[name='outcome[body]']").text.delete_prefix("\n")).to eq(manual)
      expect(record.reload).to have_attributes(status: "open", outcome_entry: nil)

      preview_selected_originals
      expect(response).to have_http_status(:ok)
      proposals = page.css("textarea[name='outcome[proposed_texts][]']").map { |field| field.text.delete_prefix("\n") }
      expect(proposals).to eq(originals)
      adopt = page.at_css("button[name='outcome[adopt]']")
      expect(adopt.text.strip).to eq("選んだ原文で相談を完結する")
      adopted = fields.merge(adopt: adopt["value"], reply_review: input_value("outcome[reply_review]"),
                             preview_token: input_value("outcome[preview_token]"), proposed_texts: proposals)
      2.times do
        post adopt.ancestors("form").first["action"], params: { outcome: adopted }
        expect(response).to have_http_status(:see_other)
      end

      expect(record.reload).to be_completed
      outcome = record.record_entries.where(kind: "outcome").sole
      signatures = [ "#{user.display_name}（対応メモ）", "#{colleague.user.display_name}（仲間の返信）" ]
      signed_body = signatures.zip(originals).map { |signature, text| "#{signature}\n#{text}" }.join("\n\n")
      expect(outcome.published_version.body).to eq(signed_body)
      expect_saved_original_sources(outcome)
      expect_single_transport
    end

    def preview_selected_originals
      button = page.at_css("button[name='outcome[use_sources]']")
      expect(button.text.strip).to eq("選んだ原文を使う")
      fallback = fields.merge(use_sources: button["value"], reply_review: input_value("outcome[reply_review]"))
      post button["formaction"], params: { outcome: fallback }
    end

    def expect_saved_original_sources(outcome)
      speakers = [ user.display_name, colleague.user.display_name ]
      sources = outcome.outcome_sources.pluck(:position, :source_version_id, :speaker_name, :adopted_text)
      expect(sources).to eq([ 0, 1 ].zip(selected_ids, speakers, originals))
    end
  end

  it "選択変更後のタイムアウトでも今の選択だけを保持して再試行できる" do
    record = consultation(member)
    previous = publish_version(record, member, body)
    replacement = publish_version(record, member, "予備のケーブルに替えました。")
    sign_in
    get new_team_record_outcome_path(team, record)
    review = input_value("outcome[reply_review]")
    stub_openai_response([ body ], kinds: %w[progress])
    post_outcome(record, source_version_ids: [ previous.id ], reply_review: review)
    summary = page.at_css("textarea[name='outcome[proposed_texts][]'][readonly]").text.strip
    fields = { source_version_ids: [ replacement.id ], reply_review: review,
               preview_token: input_value("outcome[preview_token]"), proposed_texts: [ summary ] }
    stub_openai_response([ replacement.body ], kinds: %w[progress], error: Net::ReadTimeout)
    post_outcome(record, fields)
    expect(response).to have_http_status(:unprocessable_content)
    checked_sources = page.css("input[name='outcome[source_version_ids][]'][checked]")
    expect(checked_sources.map { |box| box["value"] }).to eq([ replacement.id.to_s ])
    expect(page.text).to include("直前のAI要約", summary)
    expect(input_value("outcome[proposed_texts][]")).to eq(summary)
    expect(input_value("outcome[preview_token]")).to eq(fields[:preview_token])
    expect(page.at_css("button[name='outcome[adopt]']")).to be_nil

    stub_openai_response([ replacement.body ], kinds: %w[progress])
    post_outcome(record, fields)
    expect(response).to have_http_status(:ok)
    expect(page.at_css("textarea[name='outcome[proposed_texts][]']").text).to include(replacement.body)
    expect(transport).to eq(%i[reservation request reservation request reservation request])
  end

  it "送信対象の本文をRailsのアクションログ用ペイロードから除外する" do
    record = consultation(member)
    selected = publish_version(record, member, body)
    sign_in
    stub_openai_response([ body ])
    recorded = []
    capture_parameters = ->(*event) { recorded << event.last.fetch(:params) }

    ActiveSupport::Notifications.subscribed(capture_parameters, "start_processing.action_controller") do
      post_direct
      expect(response).to have_http_status(:ok)
      stub_openai_response([ body ], kinds: %w[progress])
      post_outcome(record, source_version_ids: [ selected.id ], body: "共有前の本文")
      expect(response).to have_http_status(:ok)
    end

    expect(recorded.first.dig("direct_share", "body")).to eq("[FILTERED]")
    expect(recorded.last.dig("outcome", "body")).to eq("[FILTERED]")
    expect(recorded.to_json).not_to include("fictional-key-for-request-specs", consultation_body, body, "共有前の本文")
  end

  context "フォームごとのCSRF保護が有効な場合" do
    around do |example|
      previous_protection = ApplicationController.allow_forgery_protection
      previous_per_form_tokens = ApplicationController.per_form_csrf_tokens
      ApplicationController.allow_forgery_protection = true
      ApplicationController.per_form_csrf_tokens = true
      example.run
    ensure
      ApplicationController.allow_forgery_protection = previous_protection
      ApplicationController.per_form_csrf_tokens = previous_per_form_tokens
    end

    before do
      member
      get new_session_path
      post session_path, params: {
        email: user.email, password: user.password, authenticity_token: input_value("authenticity_token")
      }
      expect(response).to redirect_to(account_path)
    end

    it "直接共有のフォームに描画されたトークンでプレビュー先に送れる" do
      get share_team_records_path(team)
      stub_openai_response([ body ])
      fields = direct_fields.merge(submission_key: input_value("direct_share[submission_key]"))

      post_from_button(polishing_button, direct_share: fields)

      expect(response).to have_http_status(:ok)
      expect(page.at_css("textarea[name='proposal_body']").text.strip).to eq(body)
      expect_single_transport
    end

    it "相談完結のフォームに描画されたトークンで掲載案のプレビュー先に送れる" do
      record = consultation(member)
      selected = publish_version(record, member, body)
      get new_team_record_outcome_path(team, record)
      stub_openai_response([ body ], kinds: %w[progress])

      post_from_button(polishing_button, outcome: { source_version_ids: [ selected.id ] })

      expect(response).to have_http_status(:ok)
      expect(page.at_css("textarea[name='outcome[proposed_texts][]']").text.strip).to eq(body)
      expect_single_transport
    end

    it "同じ相談完結フォームから選択した原文をプレビューできる" do
      record = consultation(member)
      selected = publish_version(record, member, body)
      get new_team_record_outcome_path(team, record)
      button = page.at_css("button[name='outcome[use_sources]']")

      post_from_button(button, outcome: { source_version_ids: [ selected.id ], use_sources: button["value"] })

      expect(response).to have_http_status(:ok)
      expect(page.at_css("textarea[name='outcome[proposed_texts][]']").text.strip).to eq(body)
      expect_no_transport
    end

    it "改ざんされたトークンはプレビュー先で拒否し、送信に進まない" do
      get share_team_records_path(team)
      stub_openai_response([ body ])
      fields = direct_fields.merge(submission_key: input_value("direct_share[submission_key]"))

      post polishing_button["formaction"], params: {
        authenticity_token: "invalid-token", direct_share: fields
      }

      expect(response).to have_http_status(:unprocessable_content)
      expect_no_transport
    end

    def post_from_button(button, fields)
      form = button.ancestors("form").first
      expect(form["action"]).not_to eq(button["formaction"])
      token = form.at_css("input[name='authenticity_token']")["value"]
      post button["formaction"], params: fields.merge(authenticity_token: token)
    end
  end

  def join_team(group, account = user)
    group.memberships.create!(user: account, role: "member", joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end

  def sign_in
    post session_path, params: { email: user.email, password: user.password }
    expect(response).to redirect_to(account_path)
  end

  def direct_fields
    { category_id: category.id, title: "送信対象外の表題", body: body }
  end

  def consultation(owner)
    ConsultationForm.new(title: "送信対象外の相談名", body: consultation_body, category_id: category.id,
                         submission_key: SecureRandom.uuid).save!(owner)
  end

  def publish_version(record, author, text, kind: "progress")
    RecordEntry.publish!(record: record, membership: author, kind: kind, body: text).latest_version
  end

  def post_direct(fields = direct_fields)
    post polish_share_team_records_path(team), params: { direct_share: fields }
  end

  def post_outcome(record, fields = {}, group: team, **selection)
    post preview_team_record_outcome_path(group, record), params: { outcome: fields.merge(selection) }
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def input_value(name)
    page.at_css("input[name='#{name}']")["value"]
  end

  def polishing_button
    page.at_css("button[aria-describedby='polish-hint']")
  end

  def expect_no_transport
    expect(transport).to be_empty
    expect(TextPolisher::DailyQuota).not_to have_received(:reserve!)
    expect(http).not_to have_received(:request)
  end

  def expect_single_transport
    expect(transport).to eq(%i[reservation request])
    expect(TextPolisher::DailyQuota).to have_received(:reserve!).with(user_id: user.id).once
    expect(http).to have_received(:request).once
  end

  def with_only_prompt(filename, dummy)
    Dir.mktmpdir do |path|
      directory = Pathname.new(path)
      directory.join(filename).write("#{dummy}\n")
      allow(Rails.configuration.x).to receive(:text_polisher_prompt_directory).and_return(directory)
      yield
    end
  end

  def stub_openai_response(texts, kinds: nil, error: nil, response: nil)
    sources = TextPolisher::SectionPlan.sources(texts)
    fixed = response || successful_response(sources) unless error
    input = kinds ? consultation_input(sources, kinds) : sources
    expected = [ "/v1/responses", input.as_json, kinds ? "CI_CONSULTATION_ONLY" : "CI_DIRECT_ONLY" ]
    allow(http).to receive(:request) do |request|
      transport << :request
      expect(request_signature(request)).to eq(expected)
      raise error if error

      fixed
    end
  end

  def consultation_input(sources, kinds)
    entries = sources.map.with_index { |source, index| source.merge(kind: kinds.fetch(index)) }
    { consultation: consultation_body, sources: entries }
  end

  def request_signature(request)
    envelope = JSON.parse(request.body)
    [ request.path, JSON.parse(envelope.fetch("input")), envelope.fetch("instructions").delete_suffix("\n") ]
  end

  def successful_response(sources)
    items = sources.map do |source|
      parts = source.fetch(:parts).map do |part|
        { part_index: part.fetch(:part_index), headings: [ "tried" ], rewrite: "", ambiguities: [], candidates: [] }
      end
      { source_index: source.fetch(:source_index), parts: parts }
    end
    content = { type: "output_text", text: { items: items }.to_json }
    payload = { status: "completed", output: [ { type: "message", role: "assistant", content: [ content ] } ] }
    Net::HTTPOK.new("1.1", "200", "OK").tap { |reply| allow(reply).to receive(:body).and_return(payload.to_json) }
  end
end
