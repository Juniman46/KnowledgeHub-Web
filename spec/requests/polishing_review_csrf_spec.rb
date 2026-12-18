require "rails_helper"

RSpec.describe "「整う」のフォーム送信とCSRF保護", type: :request do
  let(:team) { Team.create!(name: "保護を確認するチーム") }
  let(:user) { create(:user, email_verified_at: Time.current) }
  let(:membership) do
    team.memberships.create!(user: user, role: "member", joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end
  let(:category) { Category.find_or_create_by!(name: "設備・備品") }
  let(:body) { "予備の装置で正常に動作しました。" }
  let(:direct_share) { { title: "装置の動作確認", body: body, category_id: category.id } }
  let(:record) do
    ConsultationForm.new(title: "装置についての相談", body: "うまく動かないため相談します。", category_id: category.id,
                         submission_key: SecureRandom.uuid).save!(membership)
  end
  let(:version) do
    RecordEntry.publish!(record: record, membership: membership, kind: "progress", body: body).latest_version
  end
  let(:adapter) { spy("検証用の固定応答", call: [ body ]) }

  around do |example|
    csrf_protection = ApplicationController.allow_forgery_protection
    per_form_tokens = ApplicationController.per_form_csrf_tokens
    ApplicationController.allow_forgery_protection = true
    ApplicationController.per_form_csrf_tokens = true
    example.run
  ensure
    ApplicationController.allow_forgery_protection = csrf_protection
    ApplicationController.per_form_csrf_tokens = per_form_tokens
  end

  before do
    membership
    allow(TextPolisher).to receive(:adapter).and_return(adapter)
    allow(TextPolisher).to receive(:available_for?).with(membership).and_return(true)
    allow(TextPolisher).to receive(:available_for?).with(membership, consultation: true).and_return(true)
    get new_session_path
    login = page.at_css("form[action='#{session_path}'] button[type='submit']")
    submit(login, email: user.email, password: user.password)
    expect(response).to redirect_to(account_path)
  end

  it "直接共有の画面で通常の確認と公開のトークンが認証される" do
    get share_team_records_path(team)

    submit(page.at_css("input[value='共有内容を確認']"), direct_share: direct_share)
    expect(response).to have_http_status(:ok)
    submit(page.at_css("input[value='この内容で共有する']"))

    expect(response).to have_http_status(:see_other)
    expect(team.records.sole.outcome_entry.latest_version.body).to eq(body)
    expect(adapter).not_to have_received(:call)
  end

  it "直接共有の新規フォームから別送信先の掲載案を生成できる" do
    get share_team_records_path(team)

    submit(alternate_submitter("button[formaction*='polish_share']"), direct_share: direct_share)

    expect(response).to have_http_status(:ok)
    expect(page.at_css("textarea[name='proposal_body']").text.strip).to eq(body)
    expect(adapter).to have_received(:call).with(texts: [ body ]).once
  end

  it "相談完結で通常の確定先への手入力が保存される" do
    get new_team_record_outcome_path(team, record)
    form = page.at_css("form[action='#{team_record_outcome_path(team, record)}']")
    manual = form.css("input[type='submit'], button").find { |control| control["formaction"].nil? }

    submit(manual, outcome: { body: body })

    expect(response).to have_http_status(:see_other)
    expect(record.reload.outcome_entry.latest_version.body).to eq(body)
    expect(adapter).not_to have_received(:call)
  end

  it "相談完結のフォームから別送信先に掲載案生成を送れる" do
    version
    get new_team_record_outcome_path(team, record)

    submit(alternate_submitter("button[formaction][aria-describedby='polish-hint']"),
           outcome: { source_version_ids: [ version.id ] })

    expect(response).to have_http_status(:ok)
    expect(page.at_css("textarea[name='outcome[proposed_texts][]']").text.strip).to eq(body)
    expect(adapter).to have_received(:call).with(texts: [ body ]).once
  end

  it "選択した原文のプレビューを同じフォームから描画できる" do
    version
    get new_team_record_outcome_path(team, record)

    submit(alternate_submitter("button[name='outcome[use_sources]']"),
           outcome: { source_version_ids: [ version.id ] })

    expect(response).to have_http_status(:ok)
    expect(page.text).to include("選んだ原文の確認", body)
    expect(adapter).not_to have_received(:call)
  end

  it "改ざんされたトークンでは両方のプレビューを開始しない" do
    get share_team_records_path(team)
    submit(alternate_submitter("button[formaction*='polish_share']"),
           direct_share: direct_share, authenticity_token: "invalid")
    expect(response).to have_http_status(:unprocessable_content)

    version
    get new_team_record_outcome_path(team, record)
    submit(alternate_submitter("button[formaction][aria-describedby='polish-hint']"),
           outcome: { source_version_ids: [ version.id ] }, authenticity_token: "invalid")
    expect(response).to have_http_status(:unprocessable_content)
    expect(adapter).not_to have_received(:call)
  end

  context "電池の扱いを確認する場合" do
    let(:body) { "電池を入れ直したら動きました。" }

    it "直接共有の確認画面から署名と入力内容を引き継いで掲載案に進める" do
      get share_team_records_path(team)
      submit(alternate_submitter("button[formaction*='polish_share']"), direct_share: direct_share)
      submit(page.at_css("form[action*='resolve_share'] button.studio-action"), answers: { "0_0_battery" => "same" })

      expect(response).to have_http_status(:ok)
      expect(page.at_css("textarea[name='proposal_body']").text.strip).to eq("同じ電池を入れ直したら動きました。")
      expect(adapter).to have_received(:call).once
    end

    it "相談の確認画面から発言と手入力を引き継ぎ、回答後に正しい署名で確定できる" do
      version
      get new_team_record_outcome_path(team, record)
      submit(alternate_submitter("button[formaction][aria-describedby='polish-hint']"),
             outcome: { source_version_ids: [ version.id ], body: "下書き" })
      submit(page.at_css("form[action*='outcome/resolve'] button.studio-action"), answers: { "0_0_battery" => "new" })
      expect(response).to have_http_status(:ok)
      expect(page.at_css("textarea[name='outcome[body]']").text.strip).to eq("下書き")
      text = page.at_css("textarea[name='outcome[proposed_texts][]']").text.strip
      expect(text).to eq("新品の電池に交換したら動きました。")
      submit(page.at_css("button[name='outcome[adopt]']"),
             outcome: { source_version_ids: [ version.id ], proposed_texts: [ text ] })
      expect(response).to have_http_status(:see_other)
      expect(record.reload.outcome_entry.latest_version.body).to eq("【現状】\n#{user.display_name}さんの対応メモによると、#{text}")
      expect(adapter).to have_received(:call).once
    end
  end

  context "「整う」の応答を待つ間に所属が解除された場合" do
    let(:body) { "電池を入れ直したら動きました。" }

    before do
      allow(adapter).to receive(:call) do
        membership.update!(left_at: Time.current)
        [ body ]
      end
    end

    it "相談の原文・確認内容を再表示しない" do
      version
      get new_team_record_outcome_path(team, record)
      submit(alternate_submitter("button[formaction][aria-describedby='polish-hint']"),
             outcome: { source_version_ids: [ version.id ] })

      expect(response).to have_http_status(:not_found)
      expect(response.body).to be_empty
    end

    it "直接共有の確認内容も再表示しない" do
      get share_team_records_path(team)
      submit(alternate_submitter("button[formaction*='polish_share']"), direct_share: direct_share)

      expect(response).to have_http_status(:not_found)
      expect(response.body).to be_empty
    end
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def alternate_submitter(selector)
    button = page.at_css(selector)
    expect(button).to be_present
    expect(button["formaction"]).not_to eq(button.ancestors("form").first["action"])
    button
  end

  def submit(submitter, fields = {})
    form = submitter.ancestors("form").first
    defaults = form_defaults(form, submitter)
    post(submitter["formaction"] || form["action"], params: defaults.deep_merge(fields.deep_stringify_keys))
  end

  def form_defaults(form, submitter)
    pairs = form.css("input[type='hidden'][name]").map { |input| [ input["name"], input["value"] ] }
    pairs << [ submitter["name"], submitter["value"] ] if submitter["name"].present?
    Rack::Utils.parse_nested_query(URI.encode_www_form(pairs))
  end
end
