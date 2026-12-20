require "rails_helper"

RSpec.describe "新規相談の掲載案と投稿前の照合", type: :request do
  let(:team) { Team.create!(name: "スタジオ") }
  let(:category) { Category.find_or_create_by!(name: "設備・備品") }
  let(:member) { join(team) }
  let(:body) { "3番のスプリングからカタンと音がする。どこに連絡したらええかな？" }
  let(:fields) { { title: "", category_id: category.id, body: body } }
  let(:proposal) { { title: "3番のスプリングの異音", body: body.sub("。", "。\n") } }
  let(:source) { publish(join(team), "スプリング異音 <script>禁止</script>") }

  before { post session_path, params: { email: member.user.email, password: member.user.password } }

  it "AIを使わず同じチームの公開相談だけを提示し、HTMLをエスケープする" do
    source
    publish(join(Team.create!(name: "別店舗")), "非公開の異音")
    expect(TextPolisher).not_to receive(:suggest_consultation)
    expect { suggest }.not_to change(Record, :count)
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(response.parsed_body).to include("ai" => false, "title" => be_present, "body" => body)
    html = Nokogiri::HTML.fragment(response.parsed_body.fetch("matches"))
    expect(html.text).to include(source.title, "この相談に返信する")
    expect(html.text).not_to include("非公開の異音")
    expect(html.at_css("script")).to be_nil
  end

  it "外部送信を選んだときだけ相談本文を1回渡し、提案を自動投稿しない" do
    source
    allow(ConsultationSuggestion).to receive(:available_for?).and_return(true)
    expect(TextPolisher).to receive(:suggest_consultation)
      .with(membership: member, body: body).once.and_return(proposal)
    expect { suggest(use_ai: "1") }.not_to change(Record, :count)
    expect(response.parsed_body).to include("ai" => true, "body" => proposal[:body], "title" => proposal[:title])
    expect(response.parsed_body.fetch("matches")).to include("似た相談")
    expect { post confirm_team_records_path(team), params: { consultation: fields } }.not_to change(Record, :count)
    expect(response.body).to include("似た相談", "この記録を引用する")
  end

  it "外部APIが失敗しても原文と候補を返す" do
    source
    allow(ConsultationSuggestion).to receive(:available_for?).and_return(true)
    allow(TextPolisher).to receive(:suggest_consultation).and_raise(TextPolisher::QuotaExceeded)
    suggest(use_ai: "1")
    expect(response.parsed_body).to include("ai" => false, "body" => body, "notice" => include("上限"))
    expect(response.parsed_body.fetch("matches")).to include("似た相談")
  end

  it "照合が使えない場合も表題なしで確認・投稿でき、エラー詳細を返さない" do
    allow(ConsultationMatch).to receive(:find).and_raise(RuntimeError, "非公開の詳細")
    post confirm_team_records_path(team), params: { consultation: fields }, as: :json
    preview = response.parsed_body
    expect(preview.fetch("matches")).to include("このまま投稿できます")
    expect(response.body).not_to include("非公開の詳細")
    post consult_team_records_path(team), params: { confirmation: preview.fetch("confirmation") }
    expect(team.records.sole.title).to eq(preview.fetch("title"))
    expect(team.records.sole.original_entry.latest_version.body).to eq(body)
  end

  it "入力不備や所属のない利用者では外部送信も照合もしない" do
    expect(ConsultationSuggestion).not_to receive(:call)
    expect(ConsultationMatch).not_to receive(:find)
    suggest(use_ai: "1", input: fields.merge(body: " "))
    expect(response).to have_http_status(:unprocessable_content)
    member.update!(left_at: Time.current)
    suggest(use_ai: "1")
    expect(response).to have_http_status(:not_found)
  end

  it "外部応答を待つ間に退会した場合は候補を返さない" do
    allow(ConsultationSuggestion).to receive(:call) { member.update!(left_at: Time.current) }
    expect(ConsultationMatch).not_to receive(:find)
    suggest(use_ai: "1")
    expect(response).to have_http_status(:not_found)
  end

  def suggest(use_ai: "0", input: fields)
    post suggest_team_records_path(team), params: { use_ai: use_ai, consultation: input }, as: :json
  end

  def publish(author, title)
    ConsultationForm.new(fields.merge(title: title, submission_key: SecureRandom.uuid)).save!(author)
  end

  def join(studio)
    studio.memberships.create!(user: create(:user, email_verified_at: Time.current), role: "member",
                               joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end
end
