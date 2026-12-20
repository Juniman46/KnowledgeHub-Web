require "rails_helper"

RSpec.describe "過去の相談を引用した投稿", type: :request do
  let(:team) { Team.create!(name: "スタジオ") }
  let(:author) { join(team) }
  let(:peer) { join(team) }
  let(:category) { Category.find_or_create_by!(team_id: nil, name: "設備・備品") }
  let(:source) { publish_source(peer) }
  let(:supplement) { "今回は戻す時だけです。\n<script>補足</script>" }
  let(:question) { "スプリングの異音。またギシギシいうんやけど。" }
  let(:input) do
    { category_id: category.id, body: question, quoted_record_id: source.id, consultation_supplement: supplement }
  end

  before { post session_path, params: { email: author.user.email, password: author.user.password } }

  it "引用内容と補足を確認し、公開時刻を日本時間で添える。本文には引用も補足も混ぜない" do
    token = confirm
    expect(document.at_css(".consultation-supplement").text).to include(supplement)
    expect(document.at_css("details.consultation-citation").text).to include(source.title, "前回の症状")
    tamper = { consultation_supplement: "別の補足" }
    post consult_team_records_path(team), params: { confirmation: token, consultation: tamper }
    follow_redirect!
    saved = team.records.last
    stamp = saved.original_entry.published_at.in_time_zone("Tokyo").strftime("%Y/%m/%d %H:%M")
    expect(saved.original_entry.displayed_version.body).to eq(question)
    expect(document.at_css(".consultation-supplement time").text).to eq("追記 #{stamp}")
    expect(document.at_css(".consultation-supplement p").text).to eq(supplement)
    expect(document.at_css(".consultation-supplement script")).to be_nil
    expect(document.at_css(".consultation-citation a")["href"]).to eq(team_record_path(team, source))
  end

  it "同じ送信キーで補足が変わったら投稿済みの内容を維持し、修正画面に差し戻す" do
    get ask_team_records_path(team)
    input[:submission_key] = document.at_css("#consultation_submission_key")["value"]
    post consult_team_records_path(team), params: { confirmation: confirm }
    input[:consultation_supplement] = "今度は押すときだけです"
    post consult_team_records_path(team), params: { confirmation: confirm }
    expect(response).to have_http_status(:conflict)
    expect(document.at_css("#consultation_consultation_supplement").text).to include(input[:consultation_supplement])
    expect(team.records.last.consultation_supplement).to eq(supplement)
  end

  it "引用元の訂正と取り下げを反映し、相談の完結後にも今回の補足を残す" do
    token = confirm
    post consult_team_records_path(team), params: { confirmation: token }
    saved = team.records.last
    expect(saved.complete_consultation!(membership: author, body: "点検依頼済み")).to eq(:completed)
    source.original_entry.correct_body!(member: peer, body: "訂正後の症状", base_version: 1)
    get team_record_path(team, saved)
    expect(document.at_css(".consultation-citation").text).to include("訂正後の症状")
    source.reload
    source.withdraw_consultation!(peer, confirmation: source.withdrawal_confirmation(peer))
    get team_record_path(team, saved)
    expect(document.at_css(".consultation-citation")).to be_nil
    expect(response.body).not_to include("訂正後の症状", "以前の異音")
    expect(document.at_css(".consultation-supplement p").text).to eq(supplement)
  end

  it "確認後に取り下げられた引用では投稿せず、入力内容を保持する" do
    token = confirm
    source.withdraw_consultation!(peer, confirmation: source.withdrawal_confirmation(peer))
    expect { post consult_team_records_path(team), params: { confirmation: token } }.not_to change(Record, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect(document.at_css("#consultation_body").text).to include(question)
    expect(document.at_css("#consultation_consultation_supplement").text).to include(supplement)
    expect(response.body).not_to include("以前の異音")
  end

  it "他チームの記録はIDを直接指定しても確認画面に表示できない" do
    foreign = publish_source(join(Team.create!(name: "別店舗")))
    post confirm_team_records_path(team), params: { consultation: input.merge(quoted_record_id: foreign.id) }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).not_to include(foreign.title, foreign.original_entry.displayed_version.body)
  end

  def join(studio)
    studio.memberships.create!(user: create(:user, email_verified_at: Time.current), role: "member",
                               joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end

  def publish_source(member)
    ConsultationForm.new(category_id: category.id, title: "以前の異音", body: "キャリッジに異音があります。",
                         submission_key: SecureRandom.uuid).save!(member)
  end

  def confirm
    post confirm_team_records_path(team), params: { consultation: input }
    expect(response).to have_http_status(:ok)
    document.at_css("input[name='confirmation']")["value"]
  end

  def document
    Nokogiri::HTML(response.body)
  end
end
