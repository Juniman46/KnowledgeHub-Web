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
    expect(response).to redirect_to(team_records_path(team))
    saved = team.records.last
    get team_record_path(team, saved)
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

  it "確認画面でだけまとめ方を選べ、別カードを選んでも引用は残る" do
    token = confirm
    choice = document.css("input[type='checkbox'][name='group_with_source']")
    expect(choice.size).to eq(1)
    expect(choice.first["checked"]).to be_present
    expect(choice.first["form"]).to eq("consultation-post")
    expect(document.at_css(".thread-together").text).to include("今回を含む 2件", "相談中 2件")
    expect(document.at_css(".thread-separate").text).to include("今回だけ別に", source.title)

    post consult_team_records_path(team), params: { confirmation: token, group_with_source: "0" }
    expect(team.records.last).to have_attributes(quoted_record_id: source.id, consultation_thread_id: nil)
    follow_redirect!
    expect(document.at_css(".record-citation-link")["href"]).to eq(team_record_path(team, source))
    expect(document.css(".record-card").size).to eq(2)
    expect(document.at_css(".consultation-list-preview")).to be_nil
  end

  it "引用先は署名済みの相談に固定し、同じ送信のやり直しや選択変更で履歴を増やさない" do
    token = confirm
    request = { confirmation: token, group_with_source: "1", consultation: { consultation_thread_id: 999 } }
    expect { 2.times { post consult_team_records_path(team), params: request } }.to change(Record, :count).by(1)
    expect(team.records.last).to have_attributes(quoted_record_id: source.id, consultation_thread_id: source.id)
    follow_redirect!
    expect(document.css(".record-card").size).to eq(1)
    expect(document.at_css(".consultation-thread").text).to include(source.title)

    post consult_team_records_path(team), params: request.merge(group_with_source: "0")
    expect(response).to have_http_status(:conflict)
    expect(team.records.count).to eq(2)
    expect(team.records.last.consultation_thread_id).to eq(source.id)
  end

  it "続きからの引用でも直前の引用先と、まとめる起点を区別する" do
    first = source
    first.complete_consultation!(membership: peer, body: "交換したと聞きました。")
    post consult_team_records_path(team), params: { confirmation: confirm, group_with_source: "1" }
    second = team.records.last
    input.merge!(quoted_record_id: second.id, title: "その後の点検")
    token = confirm
    expect(document.at_css(".thread-together").text).to include("相談中 2件・完結 1件")
    expect(document.at_css(".thread-separate").text).to include(second.title, "相談中 1件・完結 1件")
    post consult_team_records_path(team), params: { confirmation: token, group_with_source: "1" }
    expect(team.records.last).to have_attributes(quoted_record_id: second.id, consultation_thread_id: first.id)
    expect(first.reload).to be_completed
    expect(second.reload.status).to eq("open")
  end

  it "選択値が不正な場合や、引用なしでまとめようとした場合は保存しない" do
    token = confirm
    publish = -> { post consult_team_records_path(team), params: { confirmation: token, group_with_source: "999" } }
    expect(&publish).not_to change(Record, :count)
    expect(response).to have_http_status(:unprocessable_content)
    input.except!(:quoted_record_id, :consultation_supplement)
    post consult_team_records_path(team), params: { confirmation: confirm, group_with_source: "1" }
    expect(response).to have_http_status(:unprocessable_content)
    expect(team.records.count).to eq(1)
  end

  it "HTMLで別の記録を引用し直したときも以前の補足を持ち越さない" do
    other = publish_source(peer)
    post confirm_team_records_path(team), params: { consultation: input, quote: other.id }
    expect(document.at_css("#consultation_quoted_record_id")["value"]).to eq(other.id.to_s)
    expect(document.at_css("#consultation_consultation_supplement").text).to be_blank
    expect(document.at_css("input[name='group_with_source']")).to be_nil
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
