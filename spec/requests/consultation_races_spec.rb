require "rails_helper"

RSpec.describe "別のメンバーが同時期に返信と完結を入力する", type: :request do
  let(:team) { Team.create!(name: "時計係") }
  let(:password) { "consultation-race-test-password" }
  let(:owner) { join("相談者") }
  let(:colleague) { join("返信者") }
  let(:author_session) { sign_in(owner) }
  let(:reply_session) { sign_in(colleague) }
  let(:category) { Category.find_or_create_by!(name: "設備・備品") }
  let(:extra) { Category.find_or_create_by!(name: "お客様対応") }
  let(:record) do
    ConsultationForm.new(category_id: category.id, title: "時計が止まった", body: "電池を探しています。",
                         submission_key: SecureRandom.uuid).save!(owner)
  end
  let(:filters) { { category_id: category.id, q: "時計", sort: "title" } }
  let(:detail) { team_record_path(team, record, filters) }
  let(:reply_url) { team_record_replies_path(team, record, filters) }
  let(:outcome_url) { team_record_outcome_path(team, record, filters) }
  let(:advice) { "受付に予備があります。" }
  let(:result) { "予備の電池を手配中です。" }

  before do
    reply_session.get detail
    author_session.get new_team_record_outcome_path(team, record, filters)
  end

  it "先に完結した場合は返信本文を編集して追記でき、何も保存せず中止する選択肢もある" do
    draft = reply_fields
    complete(seen_reply_id)
    reply_session.post reply_url, params: { reply: draft }
    expect(reply_session.response).to have_http_status(:conflict)
    page = document(reply_session)
    expect(page.text).to include(result)
    expect(page.at_css("textarea[name='addendum[body]']").text.strip).to eq(advice)
    cancel = page.css("a").find { |a| a.text == "中止して相談に戻る" }
    reply_session.get cancel["href"]
    expect(reply_session.response).to have_http_status(:ok)
    expect(record.record_entries.where(kind: %w[reply addendum])).to be_empty

    edited_body = "予備の電池を受付に渡しました。"
    form = page.at_css("textarea").ancestors("form").first
    fields = { body: edited_body, submission_key: form.at_css("input[name='addendum[submission_key]']")["value"] }
    2.times { reply_session.post form["action"], params: { addendum: fields } }
    expect(URI.parse(reply_session.response.location).request_uri).to eq(detail)
    expect(record.replies).to be_empty
    expect(record.addenda.sole.latest_version.body).to eq(edited_body)
    expect(record.outcome_entry.latest_version.body).to eq(result)
  end

  it "先に返信が届くたびに本文・追加カテゴリを保って再確認し、確定後の返信・結果の再送も重複しない" do
    first_draft = reply_fields
    previous = seen_reply_id
    reply_session.post reply_url, params: { reply: first_draft }
    complete(previous)
    expect_review(advice)
    previous = seen_reply_id
    reply_session.get detail
    reply_session.post reply_url, params: { reply: reply_fields.merge(body: "受付に予備が2つありました。") }
    complete(previous)
    expect_review("受付に予備が2つありました。")

    final_seen_id = seen_reply_id
    2.times { complete(final_seen_id, body: "受付の予備電池で動きました。") }
    expect(URI.parse(author_session.response.location).request_uri).to eq(detail)
    reply_session.post reply_url, params: { reply: first_draft }
    expect(reply_session.response).to have_http_status(:see_other)
    expect(record.replies.count).to eq(2)
    expect(record.addenda).to be_empty
    expect(record.record_entries.where(kind: "outcome").sole.latest_version.body).to eq("受付の予備電池で動きました。")
  end

  def document(actor)
    Nokogiri::HTML(actor.response.body)
  end

  def reply_fields
    key = document(reply_session).at_css("input[name='reply[submission_key]']")["value"]
    { body: advice, submission_key: key }
  end

  def seen_reply_id
    document(author_session).at_css("input[name='outcome[seen_reply_id]']")["value"]
  end

  def complete(seen, body: result)
    fields = { body: body, seen_reply_id: seen, additional_category_ids: [ extra.id ] }
    author_session.post outcome_url, params: { outcome: fields }
  end

  def expect_review(advice_text)
    expect(author_session.response).to have_http_status(:conflict)
    page = document(author_session)
    expect_review_options(page, advice_text)
    expect_retained_fields(page)
    expect(record.reload).to have_attributes(status: "open", outcome_entry: nil)
  end

  def expect_review_options(page, advice_text)
    expect(page.text).to include(colleague.user.display_name, advice_text, "内容を見直す")
    expect(page.at_css("input[type=submit]")["value"]).to eq("このまま完結する")
  end

  def expect_retained_fields(page)
    expect(page.at_css("textarea[name='outcome[body]']").text.strip).to eq(result)
    expect(page.at_css("input[type=checkbox][value='#{extra.id}']")["checked"]).to be_present
  end

  def join(name)
    user = create(:user, display_name: name, password: password, email_verified_at: Time.current)
    team.memberships.create!(user: user, role: "member", joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end

  def sign_in(member)
    actor = ActionDispatch::Integration::Session.new(Rails.application)
    actor.post session_path, params: { email: member.user.email, password: password }
    expect(actor.response).to have_http_status(:see_other)
    actor
  end
end
