require "rails_helper"

RSpec.describe "相談投稿", type: :request do
  let(:team) { Team.create!(name: "相談テスト") }
  let(:user) { create(:user, email_verified_at: Time.current) }
  let!(:membership) do
    team.memberships.create!(user: user, role: "member", joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end
  let(:category) { Category.find_or_create_by!(name: "設備・備品") }

  before { post session_path, params: { email: user.email, password: user.password } }

  it "カテゴリを引き継ぎ、確認と修正では保存せず、修正後の原文を一度だけ保存する" do
    get ask_team_records_path(team), params: { category_id: category.id }
    expect(html.at_css("option[selected]")["value"]).to eq(category.id.to_s)
    input = draft
    expect { post confirm_team_records_path(team), params: { consultation: input } }.not_to change(Record, :count)
    expect(response.body).to include("投稿内容を確認")
    expect do
      post confirm_team_records_path(team), params: { consultation: input, edit: "1" }
    end.not_to change(Record, :count)
    expect(html.at_css("textarea").text.delete_prefix("\n")).to eq(input[:body])
    input[:body] = "修正後の原文です。\n予備の留め具はありますか？"
    post confirm_team_records_path(team), params: { consultation: input }
    token = html.at_css("input[name='confirmation']")["value"]
    expect { 2.times { post consult_team_records_path(team), params: { confirmation: token } } }
      .to change(Record, :count).by(1).and change(RecordCategory, :count).by(1)
      .and change(RecordEntry, :count).by(1).and change(EntryVersion, :count).by(1)
    saved = team.records.last
    expect(saved).to have_attributes(status: "open", origin: "consultation", opened_by_membership: membership)
    expect(saved.original_entry.latest_version.body).to eq(input[:body])
    follow_redirect!
    expect(response.body).to include("相談の原文", "修正後の原文です。")
  end

  it "指定なしではカテゴリを選べる" do
    get ask_team_records_path(team)
    expect(html.at_css("select").text).to include("選んでください")
  end

  it "空欄や存在しないカテゴリでは関連データも保存しない" do
    get ask_team_records_path(team)
    input = draft.merge(category_id: -1, title: " ", body: " ")
    expect { post confirm_team_records_path(team), params: { consultation: input } }.not_to change(Record, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("入力内容を確認してください")
  end

  it "確認トークンのない直接確定を拒否する" do
    expect { post consult_team_records_path(team), params: { consultation: draft } }.not_to change(Record, :count)
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "保存途中の例外では4テーブルすべてをロールバックする" do
    form = ConsultationForm.new(category_id: category.id, title: "棚", body: "相談", submission_key: "rollback")
    allow_any_instance_of(EntryVersion).to receive(:save!).and_raise(ActiveRecord::RecordInvalid)
    counts = [ Record, RecordCategory, RecordEntry, EntryVersion ].map(&:count)
    expect { form.save!(membership) }.to raise_error(ActiveRecord::RecordInvalid)
    expect([ Record, RecordCategory, RecordEntry, EntryVersion ].map(&:count)).to eq(counts)
  end

  it "同じチームの別メンバーは原文を読めて、退会後は読めない" do
    record = ConsultationForm.new(category_id: category.id, title: "棚", body: "原文です",
                                  submission_key: "reader").save!(membership)
    reader = create(:user, email_verified_at: Time.current)
    reader_membership = team.memberships.create!(user: reader, role: "member", joined_at: Time.current,
                                                 welcome_seen_at: Time.current)
    delete session_path
    post session_path, params: { email: reader.email, password: reader.password }
    get team_record_path(team, record)
    expect(response.body).to include("原文です")
    reader_membership.update!(left_at: Time.current)
    get team_record_path(team, record)
    expect(response).to have_http_status(:not_found)
  end

  it "確認後に退会した利用者は確定できない" do
    get ask_team_records_path(team)
    post confirm_team_records_path(team), params: { consultation: draft }
    token = html.at_css("input[name='confirmation']")["value"]
    membership.update!(left_at: Time.current)
    expect { post consult_team_records_path(team), params: { confirmation: token } }.not_to change(Record, :count)
    expect(response).to have_http_status(:not_found)
  end

  it "確認トークンの改ざんを拒否する" do
    get ask_team_records_path(team)
    post confirm_team_records_path(team), params: { consultation: draft }
    token = "#{html.at_css("input[name='confirmation']")['value']}tampered"
    expect { post consult_team_records_path(team), params: { confirmation: token } }.not_to change(Record, :count)
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "所属のないチームへの確認と確定を拒否する" do
    other = Team.create!(name: "別チーム")
    post confirm_team_records_path(other), params: { consultation: draft }
    expect(response).to have_http_status(:not_found)
    post consult_team_records_path(other)
    expect(response).to have_http_status(:not_found)
  end

  it "未ログインでは確認も確定もできない" do
    delete session_path
    post confirm_team_records_path(team)
    expect(response).to redirect_to(new_session_path)
    post consult_team_records_path(team)
    expect(response).to redirect_to(new_session_path)
  end

  it "歓迎画面を未確認なら投稿フォームより先に歓迎画面を開く" do
    membership.update!(welcome_seen_at: nil)
    get ask_team_records_path(team)
    expect(response).to redirect_to(team_welcome_path(team))
    post confirm_team_records_path(team)
    expect(response).to redirect_to(team_welcome_path(team))
    post consult_team_records_path(team)
    expect(response).to redirect_to(team_welcome_path(team))
  end

  it "他チームの記録IDを自分のチームのURLに入れても原文を読めない" do
    other = Team.create!(name: "別チーム")
    other_member = other.memberships.create!(user: create(:user), role: "member", joined_at: Time.current)
    form = ConsultationForm.new(category_id: category.id, title: "別の相談", body: "秘密の原文", submission_key: "other")
    record = form.save!(other_member)
    get team_record_path(team, record)
    expect(response).to have_http_status(:not_found)
    expect(response.body).not_to include("秘密の原文")
  end

  { "title" => "表題順", "updated" => "更新順" }.each do |sort, label|
    [ false, true ].each do |edit|
      it "#{label}の一覧から入り、#{edit ? '確認と修正を経て' : '直接'}戻るリンクで元の並び順に戻る" do
        first = sorted_record("あの相談", 2.days.ago)
        second = sorted_record("いの相談", 1.day.ago)
        get team_records_path(team), params: { sort: sort }
        get html.css("a").find { |link| link.text == "みんなに聞く" }["href"]

        if edit
          input = draft
          post html.at_css("form")["action"], params: { consultation: input }
          form = html.css("form").find { |element| element.at_css("button[name='edit']") }
          fields = form.css("input[type='hidden']").to_h { |field| [ field["name"], field["value"] ] }
          post form["action"], params: Rack::Utils.parse_nested_query(fields.to_query).merge("edit" => "1")
          expect(html.at_css("input[name='consultation[title]']")["value"]).to eq(input[:title])
          expect(html.at_css("textarea").text.delete_prefix("\n")).to eq(input[:body])
          expect(html.at_css("option[selected]")["value"]).to eq(input[:category_id].to_s)
        end

        get html.css("a").find { |link| link.text == "チームの記録に戻る" }["href"]
        expect(response).to have_http_status(:ok)
        expect(html.at_css(".records-sort [aria-current='true']").text).to eq(label)
        expected = sort == "title" ? [ first.title, second.title ] : [ second.title, first.title ]
        expect(html.css(".record-card h2").map { |title| title.text.strip }).to eq(expected)
      end
    end
  end

  def sorted_record(title, updated_at)
    record = ConsultationForm.new(category_id: category.id, title: title, body: "原文",
                                  submission_key: title).save!(membership)
    record.update!(updated_at: updated_at)
    record
  end

  def html
    Nokogiri::HTML(response.body)
  end

  def draft
    { category_id: category.id, title: "棚の留め具", body: "予備はありますか？",
      submission_key: html.at_css("input[name='consultation[submission_key]']")&.[]("value") }
  end
end
