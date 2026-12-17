require "rails_helper"

RSpec.describe "直接共有で入力と確認を往復する", type: :request do
  let(:team) { Team.create!(name: "設備の担当チーム") }
  let(:user) { create(:user, display_name: "ユイ", email_verified_at: Time.current) }
  let(:membership) do
    team.memberships.create!(user: user, role: "member", joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end
  let(:category) { Category.find_or_create_by!(name: "設備・備品") }
  let(:other_category) { Category.find_or_create_by!(name: "お客様対応") }
  let(:original) { "購入店へ問い合わせました。" }
  let(:edited) { "購入店に確認しました。返事を待っています。" }
  let(:fields) do
    get share_team_records_path(team)
    key = page.at_css("input[name='direct_share[submission_key]']")["value"]
    { title: "元の表題", category_id: category.id, body: original, submission_key: key }
  end

  before do
    membership
    post session_path, params: { email: user.email, password: user.password }
    expect(response).to redirect_to(account_path)
    allow(TextPolisher).to receive(:available_for?).with(membership).and_return(true)
    part = { text: original, original: original, ambiguities: [], candidates: [] }
    proposal = TextPolisher::Review.new([ [ part ] ])
    allow(TextPolisher).to receive(:review).with(texts: [ original ], membership: membership).and_return(proposal)
  end

  { "表題" => :title, "カテゴリ" => :category_id }.each do |label, field|
    it "#{label}だけ変えて確認画面を往復しても編集案を採用できる" do
      return_to_input_with_edit
      value = field == :title ? "変更後の表題" : other_category.id
      updated = fields.merge(field => value)
      submit("原文で共有内容を確認", updated)
      expect(page.text).to include(original)
      expect(page.text).not_to include(edited)
      submit("戻って修正", updated)
      submit("編集した掲載案に戻る", updated)
      expect(page.at_css("textarea[name='proposal_body']").text.strip).to eq(edited)
      submit("掲載案で共有内容を確認", updated)
      expect(page.text).to include(edited)

      publish_twice
      record = team.records.sole
      expect(record.title).to eq(updated.fetch(:title))
      expect(record.primary_category.id).to eq(updated.fetch(:category_id))
      expect(record.original_entry.published_version.body).to eq(original)
      expect(record.outcome_entry.published_version.body).to eq(edited)
      expect(record.outcome_entry.outcome_sources.sole).to have_attributes(
        source_version: record.original_entry.published_version, speaker_name: "ユイ"
      )
      expect(TextPolisher).to have_received(:review).once
    end
  end

  it "原文が変わった掲載案を控えとして残し、古い採用操作を拒否して現在の原文を保存する" do
    return_to_input_with_edit
    updated = fields.merge(body: "メーカーへ問い合わせました。")
    submit("原文で共有内容を確認", updated)
    expect(page.text).to include(updated.fetch(:body), "編集控えは変更前の原文に対応しています。")
    submit("戻って修正", updated)
    expect_stale_copy

    post confirm_share_team_records_path(team), params: draft_data(page).merge(direct_share: updated, use_proposal: "1")
    expect(response).to have_http_status(:unprocessable_content)
    expect(page.at_css("[role='alert']").text).to include("もう一度「整う」を押してください")
    expect(page.at_css("input[name='confirmation']")).to be_nil
    expect_stale_copy

    submit("原文で共有内容を確認", updated)
    publish_twice
    record = team.records.sole
    expect(record.original_entry.published_version.body).to eq(updated.fetch(:body))
    expect(record.outcome_entry.published_version.body).to eq(updated.fetch(:body))
    expect(record.outcome_entry.outcome_sources).to be_empty
    expect(TextPolisher).to have_received(:review).once
  end

  it "AIが無効になった場合は古い掲載案を拒否し、現在の原文で共有できるよう案内する" do
    return_to_input_with_edit
    allow(TextPolisher).to receive(:available_for?).with(membership).and_return(false)
    updated = fields.merge(body: "メーカーへ問い合わせました。")

    post confirm_share_team_records_path(team), params: draft_data(page).merge(direct_share: updated, use_proposal: "1")

    expect(response).to have_http_status(:unprocessable_content)
    alert = page.at_css("[role='alert']").text
    expect(alert).to include("入力した原文を確認して共有してください")
    expect(alert).not_to include("整う")
    expect(form_button("整う")).to be_nil
    expect(page.at_css("input[name='confirmation']")).to be_nil
    expect_stale_copy

    submit("原文で共有内容を確認", updated)
    publish_twice

    record = team.records.sole
    expect(record.original_entry.published_version.body).to eq(updated.fetch(:body))
    expect(record.outcome_entry.published_version.body).to eq(updated.fetch(:body))
    expect(record.outcome_entry.outcome_sources).to be_empty
    expect(TextPolisher).to have_received(:review).once
  end

  def return_to_input_with_edit
    submit("整う", fields)
    submit("入力に戻る", fields, proposal_body: edited)
  end

  def expect_stale_copy
    document = page
    expect(draft_data(document)[:proposal_body]).to eq(edited)
    expect(document.text).to include("変更前の原文に対応しています", original)
    expect(document.at_css("button[name='edit_proposal'], button[name='use_proposal']")).to be_nil
  end

  def publish_twice
    token = page.at_css("input[name='confirmation']")["value"]
    2.times { post publish_share_team_records_path(team), params: { confirmation: token } }
    expect(response).to have_http_status(:see_other)
  end

  def submit(label, direct_share, overrides = {})
    button = form_button(label)
    form = button.ancestors("form").first
    params = draft_data(form).merge(overrides).merge(direct_share: direct_share)
    name = button["name"]
    params[name] = button["value"] if name
    post button["formaction"] || form["action"], params: params
    expect(response).to have_http_status(:ok)
  end

  def form_button(label)
    page.css("button, input[type='submit']").find { |node| node.text.strip == label || node["value"] == label }
  end

  def draft_data(container)
    input = container.at_css("[name='proposal_body']")
    token = container.at_css("input[name='source_token']")
    { source_token: token&.[]("value"), proposal_body: field_value(input) }
  end

  def field_value(input)
    return unless input
    return input["value"] unless input.name == "textarea"

    # A browser ignores the first markup newline after a textarea start tag.
    input.text.delete_prefix("\n")
  end

  def page
    Nokogiri::HTML(response.body)
  end
end
