require "rails_helper"

RSpec.describe "チーム専用カテゴリ", type: :request do
  let(:team) { Team.create!(name: "本店") }
  let(:other) { Team.create!(name: "別店舗") }
  let(:user) { create(:user, email_verified_at: Time.current) }
  let!(:member) do
    team.memberships.create!(user: user, role: "member", joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end
  let!(:common) { Category.find_or_create_by!(team_id: nil, name: "設備・備品") }
  let!(:local) { Category.create!(team: team, name: "レッスン") }
  let!(:foreign) { Category.create!(team: other, name: "別店舗専用") }
  let(:draft) { { title: "練習会", body: "日曜の午前中に集まりませんか？", category_id: local.id } }

  before { post session_path, params: { email: user.email, password: user.password } }

  it "一覧、相談、共有には共通と自チームのカテゴリだけが並び、他チームの絞り込みは引き継がない" do
    consultation = ConsultationForm.new(draft.merge(submission_key: SecureRandom.uuid)).save!(member)
    [ team_records_path(team), ask_team_records_path(team), share_team_records_path(team),
      new_team_record_outcome_path(team, consultation) ].each do |path|
      get path, params: { category_id: foreign.id }
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(common.name, local.name)
      expect(response.body).not_to include(foreign.name)
      expect(response.body).not_to include("category_id=#{foreign.id}")
    end
  end

  it "専用カテゴリを共有の主・追加カテゴリに指定して保存し、追加カテゴリで絞り込める" do
    extra = Category.create!(team: team, name: "スタジオ運営")
    token = confirmation_for(extra)
    post publish_share_team_records_path(team), params: { confirmation: token }
    expect(team.records.sole.categories).to match_array([ local, extra ])
    get team_records_path(team), params: { category_id: extra.id }
    expect(response.body).to include(draft[:title])
    get team_records_path(team), params: { category_id: common.id }
    expect(response.body).not_to include(draft[:title])
  end

  it "他チームの主・追加カテゴリを直接指定しても相談・共有の確認に進めない" do
    invalid = draft.merge(category_id: foreign.id, team_id: other.id)
    post confirm_team_records_path(team), params: { consultation: invalid }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).not_to include(foreign.name)
    [ invalid, draft.merge(additional_category_ids: [ foreign.id ]) ].each do |input|
      post confirm_share_team_records_path(team), params: { direct_share: input }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).not_to include(foreign.name)
    end
  end

  it "共有の確認後に追加カテゴリが他チーム専用に変わった場合は、署名済みでも保存しない" do
    extra = Category.create!(team: team, name: "限定講座")
    token = confirmation_for(extra)
    extra.update!(team: other)
    expect { post publish_share_team_records_path(team), params: { confirmation: token } }.not_to change(Record, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).not_to include(extra.name)
  end

  it "相談の完結時も同じ制限で追加カテゴリを検証し、選び直せる" do
    record = ConsultationForm.new(draft.merge(category_id: common.id, submission_key: SecureRandom.uuid)).save!(member)
    path = team_record_outcome_path(team, record)
    post path, params: { outcome: { body: "開催決定", additional_category_ids: [ foreign.id ] } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).not_to include(foreign.name)
    expect(record.reload).not_to be_completed
    post path, params: { outcome: { body: "開催決定", additional_category_ids: [ local.id ] } }
    expect(response).to have_http_status(:see_other)
    expect(record.reload.additional_categories).to eq([ local ])
  end

  it "保存時の所属を優先し、関連付けからも他チームのカテゴリを追加できない" do
    invalid = draft.merge(team_id: other.id, category_id: foreign.id, submission_key: SecureRandom.uuid)
    form = ConsultationForm.new(invalid)
    expect { form.save!(member) }.to raise_error(ActiveModel::ValidationError)
    record = ConsultationForm.new(draft.merge(submission_key: SecureRandom.uuid)).save!(member)
    expect(record.record_categories.build(category: foreign)).not_to be_valid
  end

  it "使用中の専用カテゴリを共通カテゴリへ変更できない" do
    ConsultationForm.new(draft.merge(submission_key: SecureRandom.uuid)).save!(member)
    expect(local.update(team: nil)).to be(false)
    expect(local.reload.team).to eq(team)
  end

  def confirmation_for(extra)
    input = draft.merge(additional_category_ids: [ extra.id ])
    post confirm_share_team_records_path(team), params: { direct_share: input }
    Nokogiri::HTML(response.body).at_css("input[name='confirmation']")["value"]
  end
end
