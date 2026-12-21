require "rails_helper"

RSpec.describe "投稿せずに解決した相談", type: :request do
  let(:team) { Team.create!(name: "スタジオ") }
  let(:member) { join(team) }
  let(:colleague) { join(team) }
  let(:category) { Category.find_or_create_by!(name: "設備・備品") }
  let(:source) { resolved_record(colleague) }
  let(:history) { team_consultation_resolutions_path(team) }
  let(:detail) { team_consultation_resolution_path(team, ConsultationResolution.last) }
  let(:input) do
    { category_id: category.id, title: "", body: "確認先を知りたいです。", submission_key: key(member),
      original_body: "カタンって音がしてん。\nどこに連絡しよう？", proposed_title: "スプリングの点検先",
      consultation_supplement: "今回は3番です", had_photo: "1" }
  end

  before { login(member) }

  it "相談中は完結後に解決を選べると伝え、候補でも記録の中でも引用を返信より先に案内する" do
    source.update!(status: "open")
    card = suggested_card
    expect(card.text).to include("この相談はまだ完結していません", "相談が完結すると使えます")
    expect(card.css("button").map { |button| button.text.strip })
      .to eq(%w[記録を読む この記録を引用して相談する この相談に返信する])

    get reader_team_record_path(team, source), as: :json
    expect(response.parsed_body.fetch("html")).to include("この相談はまだ完結していません")
    get ask_team_records_path(team)
    actions = html.css("dialog#consultation-reader footer button").map { |button| button.text.strip }
    expect(actions.first(2)).to eq(%w[この記録を引用して相談する この相談に返信する])
  end

  it "完結した候補には解決済みの件数と解決後の扱いを伝え、他の人の下書きは出さない" do
    resolve
    delete session_path
    login(colleague)
    card = suggested_card
    expect(card.css("button").map { |button| button.text.strip })
      .to eq(%w[記録を読む この記録を引用して相談する この記録で解決した])
    expect(card.text).to include("解決件数に1件加えます", "自分だけ", "写真は保存されません")
    expect(card.at_css(".resolution-count").text).to include("1件")
    expect(card.text).not_to include(input[:original_body], "まだ完結していません")
    get reader_team_record_path(team, source), as: :json
    reader = Nokogiri::HTML.fragment(response.parsed_body.fetch("html"))
    expect(reader.at_css(".resolution-count").text).to include("1件")
    expect(reader.text).not_to include(input[:original_body], "まだ完結していません")
  end

  it "同じ入力を二度送っても解決は一件で、チームに投稿せず、原文を本人だけの履歴に残す" do
    source
    expect { 2.times { resolve } }.to change(ConsultationResolution, :count).by(1)
    expect(team.records.count).to eq(1)
    expect(response).to redirect_to(detail)
    follow_redirect!
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(response.body).to include("投稿せずに解決しました", "助かった", "写真は保存していません")
    edited, original = html.css("details:not([open])")
    expect(edited.text).to include(input[:body])
    expect(original.text).to include(input[:original_body], input[:consultation_supplement])
    expect(html.at_css(".resolution-count").text).to include("1件", "今回の1件を含む")
    expect(response.body).to include("チームに伝わるのは件数だけ", "あなただけの下書き")

    get team_records_path(team)
    expect(html.at_css(".resolution-history-link")["href"]).to eq(history)
    expect(response.body).not_to include(input[:original_body])
    get history
    expect(html.at_css(".resolution-history-item")["href"]).to eq(detail)
    expect(response.body).to include(input[:original_body])
  end

  it "提案なしで解決したときも表題と本文を原文として安全に表示する" do
    draft = input.slice(:category_id, :submission_key).merge(title: "表題", body: "<script>本文</script>")
    resolve(draft)
    follow_redirect!
    original = html.at_css("details")
    expect(original.text).to include(draft[:title], draft[:body])
    expect(original.at_css("script")).to be_nil
  end

  it "別々の相談を数え、同じチームの別人には件数だけ表示し、原文や取り消しへのアクセスを拒否する" do
    resolve
    resolve(input.merge(submission_key: key(member)))
    delete session_path
    login(colleague)
    get team_record_path(team, source)
    expect(html.at_css(".resolution-count").text).to include("2件")
    expect(response.body).not_to include(input[:original_body])
    get history
    expect(response.body).not_to include(input[:original_body])
    get detail
    expect(response).to have_http_status(:not_found)
    expect { delete detail }.not_to change(ConsultationResolution, :count)
    expect(response).to have_http_status(:not_found)
  end

  it "解決の取り消しで本文とカテゴリを戻し、添付を保存せず再選択を促す" do
    resolve(input.merge(photo: "NOT_AN_IMAGE", photo_digest: "fake"))
    expect(ConsultationResolution.last.draft_payload).not_to have_key("photo")
    expect(ConsultationResolution.last.draft_payload).not_to have_key("photo_digest")
    expect { delete detail }.to change(ConsultationResolution, :count).by(-1)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("写真はもう一度選んでください")
    expect(html.at_css("textarea[name='consultation[body]']").text).to include(input[:body])
    expect(html.at_css("option[selected]")["value"]).to eq(category.id.to_s)
    expect(html.at_css("input[name='consultation[submission_key]']")["value"]).to eq(input[:submission_key])
    expect(html.at_css("input[name='consultation[quoted_record_id]']")["value"]).to eq(source.id.to_s)
    expect(html.at_css("textarea[name='consultation[consultation_supplement]']").text)
      .to include(input[:consultation_supplement])
    get team_record_path(team, source)
    expect(html.at_css(".resolution-count")).to be_nil
  end

  it "不正な送信キー、本文のない入力、他チームのカテゴリでは解決できない" do
    hidden = Category.create!(name: "専用", team: Team.create!(name: "別"))
    [ { submission_key: "invalid" }, { submission_key: key(colleague) }, { body: " " },
      { category_id: hidden.id } ].each do |fields|
      expect { resolve(input.merge(fields)) }.not_to change(ConsultationResolution, :count)
      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  it "相談中や取り下げ済みの記録、共有、他チームの記録を解決元にできない" do
    other = resolved_record(join(Team.create!(name: "別")))
    reject_source(other)
    source.update!(status: "open")
    reject_source(source)
    source.update!(status: "withdrawn")
    reject_source(source)
    source.update!(origin: "direct_share", status: "completed")
    reject_source(source)
  end

  it "解決した後も参照元の公開状態と退会を再確認する" do
    resolve
    source.update!(status: "withdrawn")
    get detail
    expect(response).to have_http_status(:not_found)
    get history
    expect(response.body).not_to include(input[:original_body])
    delete detail
    expect(response).to have_http_status(:not_found)
    source.update!(status: "completed")
    member.update!(left_at: Time.current)
    get detail
    expect(response).to have_http_status(:not_found)
    get history
    expect(response).to have_http_status(:not_found)
    reject_source(source)
  end

  it "すでに投稿した相談を二重に解決として扱わない" do
    ConsultationForm.new(input.slice(:body, :submission_key, :category_id).merge(title: "投稿済み")).save!(member)
    reject_source(source)
  end

  it "別タブで書き換えた同じキーの下書きを解決済みの入力として扱わない" do
    resolve
    expect { resolve(input.merge(body: "こちらは新しい入力")) }.not_to change(ConsultationResolution, :count)
    expect(response).to have_http_status(:conflict)
    expect(ConsultationResolution.sole.draft_payload.fetch("body")).to eq(input[:body])
  end

  it "解決後に別タブの確認画面から投稿したり、別の記録に付け替えたりできない" do
    post confirm_team_records_path(team), params: { consultation: input.slice(:category_id, :submission_key, :body) }
    token = html.at_css("input[name='confirmation']")["value"]
    resolve
    expect { post consult_team_records_path(team), params: { confirmation: token } }.not_to change(Record, :count)
    expect(response).to have_http_status(:not_found)
    reject_source(resolved_record(colleague))
    expect(ConsultationResolution.sole.record).to eq(source)
  end

  it "取り下げ時は解決元を非表示にし未投稿の内容も残さない" do
    resolve
    path = detail
    confirmation = source.withdrawal_confirmation(colleague)
    expect { source.withdraw_consultation!(colleague, confirmation: confirmation) }
      .to change(ConsultationResolution, :count).by(-1)
    get path
    expect(response).to have_http_status(:not_found)
  end

  it "未ログインや初回案内前に解決の履歴を表示しない" do
    resolve
    member.update!(welcome_seen_at: nil)
    get detail
    expect(response).to redirect_to(team_welcome_path(team))
    delete session_path
    get history
    expect(response).to redirect_to(new_session_path)
    expect { delete detail }.not_to change(ConsultationResolution, :count)
    expect(response).to redirect_to(new_session_path)
  end

  it "別のユーザーの体験チームでは所属があっても解決できない" do
    team.update!(trial_owner: colleague.user)
    reject_source(source)
    get history
    expect(response).to have_http_status(:not_found)
  end

  it "未投稿の文章や編集案をリクエストやSQLのログに残さない" do
    marker = "ResolutionInput#{SecureRandom.hex(8)}"
    fields = %i[title body original_title original_body proposed_title proposed_body edited_title edited_body
                consultation_supplement].index_with(marker)
    logs = capture_request_logs do
      resolve(input.merge(fields))
      follow_redirect!
      get history
      delete detail
    end
    expect(logs).to include("ConsultationResolution Create")
    expect(logs.include?(marker)).to be(false)
  end

  def suggested_card
    post suggest_team_records_path(team), params: { consultation: { category_id: category.id, body: "異音" } }, as: :json
    Nokogiri::HTML.fragment(response.parsed_body.fetch("matches")).at_css("article[data-match-id='#{source.id}']")
  end

  def resolve(fields = input, record = source)
    post history, params: { record_id: record.id, consultation: fields }
  end

  def reject_source(record)
    expect { resolve(input, record) }.not_to change(ConsultationResolution, :count)
    expect(response).to have_http_status(:not_found)
  end

  def key(owner)
    Rails.application.message_verifier(:consultation).generate([ owner.id, SecureRandom.uuid ], purpose: :submission)
  end

  def login(owner)
    post session_path, params: { email: owner.user.email, password: owner.user.password }
  end

  def join(group)
    group.memberships.create!(user: create(:user, email_verified_at: Time.current), role: "member",
                              joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end

  def resolved_record(owner)
    record = owner.team.records.create!(title: "異音がする", opened_by_membership: owner,
                                        origin: "consultation", status: "completed")
    RecordEntry.publish!(record: record, membership: owner, kind: "original", body: "連絡先は？")
    RecordEntry.publish!(record: record, membership: owner, kind: "outcome", body: "受付に伝えました")
    record
  end

  def html
    Nokogiri::HTML(response.body)
  end
end
