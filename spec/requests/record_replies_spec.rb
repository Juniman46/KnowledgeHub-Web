require "rails_helper"

RSpec.describe "相談への返信", type: :request do
  let(:team) { Team.create!(name: "朝凪スタジオ") }
  let(:owner) { create(:user, display_name: "相談スタッフ", email_verified_at: Time.current) }
  let(:colleague) { create(:user, display_name: "返信スタッフ", email_verified_at: Time.current) }
  let(:opener) { join(team, owner) }
  let!(:replier) { join(team, colleague) }
  let!(:record) do
    category = Category.find_or_create_by!(name: "設備・備品")
    ConsultationForm.new(category_id: category.id, title: "タオル棚の留め具", body: "予備はどこですか？",
                         submission_key: "reply-example").save!(opener)
  end
  let(:reply_body) { "受付の引き出しです。\n左側を見てください。" }

  before { sign_in(colleague) }

  it "詳細のフォームで返信すると、返信者と初版を1件ずつ保存し、相談者に原文が表示される" do
    get team_record_path(team, record, sort: "title")
    action, fields = reply_submission
    expect { post action, params: fields }
      .to change(RecordEntry, :count).by(1).and change(EntryVersion, :count).by(1)
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(team_record_path(team, record, sort: "title"))
    reply = record.replies.sole
    expect(reply).to have_attributes(author_membership: replier, author_name: colleague.display_name)
    expect(reply.entry_versions.sole).to have_attributes(version_no: 1, body: reply_body, editor_membership: replier)

    delete session_path
    sign_in(owner)
    get team_record_path(team, record)
    section = html.css("section").find { |item| item.at_css("h2")&.text&.strip == "仲間の返信" }
    expect(section.text).to include(colleague.display_name, reply_body)
  end

  it "更新順からの返信では並べ替え指定のない詳細へ戻る" do
    post_reply
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(team_record_path(team, record))
  end

  it "同じフォームの再送信は重複せず、新しく開いたフォームの同じ本文は別の返信になる" do
    get team_record_path(team, record)
    action, fields = reply_submission
    expect { 2.times { post action, params: fields } }
      .to change(RecordEntry, :count).by(1).and change(EntryVersion, :count).by(1)
    expect(response).to have_http_status(:see_other)

    get team_record_path(team, record)
    fresh_action, fresh_fields = reply_submission
    expect { post fresh_action, params: fresh_fields }
      .to change(RecordEntry, :count).by(1).and change(EntryVersion, :count).by(1)
  end

  [ {}, { body: " \n " } ].each do |input|
    it "本文#{input.empty? ? 'の指定がない' : 'が空白だけ'}ときはエラーを表示し返信を保存しない" do
      counts = [ RecordEntry.count, EntryVersion.count ]
      post team_record_replies_path(team, record), params: { reply: input.merge(submission_key: SecureRandom.uuid) }

      expect(response).to have_http_status(:unprocessable_content)
      expect(html.at_css("[role='alert']").text.strip).to be_present
      expect(html.at_css("h1").text.strip).to eq(record.title)
      expect(reply_form).to be_present
      expect([ RecordEntry.count, EntryVersion.count ]).to eq(counts)
    end
  end

  it "無効な投稿識別子では保存しない" do
    expect do
      post team_record_replies_path(team, record), params: { reply: { body: reply_body, submission_key: "invalid" } }
    end.not_to change(RecordEntry, :count)
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "相談者自身には返信フォームを表示せず、直接の投稿も受け付けない" do
    delete session_path
    sign_in(owner)
    expect_no_form_or_reply
  end

  it "完結済みの相談には返信を投稿できない" do
    record.update!(status: "completed")
    get team_record_path(team, record)
    expect(reply_form).to be_nil
    expect { post_reply }.not_to change(RecordEntry, :count)
    expect(response).to have_http_status(:conflict)
    expect(html.at_css("textarea[name='addendum[body]']").text.strip).to eq(reply_body)
  end

  it "直接共有の記録には返信を投稿できない" do
    record.update!(origin: "direct_share")
    expect_no_form_or_reply
  end

  it "歓迎画面の確認前は返信を書き込めない" do
    replier.update!(welcome_seen_at: nil)
    expect { post_reply }.not_to change(RecordEntry, :count)
    expect(response).to redirect_to(team_welcome_path(team))
  end

  it "未ログインでは返信を投稿できない" do
    delete session_path
    expect { post_reply }.not_to change(RecordEntry, :count)
    expect(response).to redirect_to(new_session_path)
  end

  it "別チームの所属や退会済みの所属で返信を投稿できない" do
    other_team = Team.create!(name: "別のスタジオ")
    join(other_team, colleague)
    replier.update!(left_at: Time.current)

    [ team, other_team ].each do |group|
      expect { post_reply(group) }.not_to change(RecordEntry, :count)
      expect(response).to have_http_status(:not_found)
      expect(response.body).not_to include(record.title)
    end
  end

  def join(group, user)
    group.memberships.create!(user: user, role: "member", joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end

  def sign_in(user)
    post session_path, params: { email: user.email, password: user.password }
    expect(response).to redirect_to(account_path)
  end

  def html
    Nokogiri::HTML(response.body)
  end

  def reply_form
    html.css("form").find { |form| form.at_css("textarea[name='reply[body]']") }
  end

  def post_reply(group = team)
    post team_record_replies_path(group, record),
         params: { reply: { body: reply_body, submission_key: SecureRandom.uuid } }
  end

  def reply_submission
    form = reply_form
    expect(form).to be_present
    fields = form.css("input[type='hidden'][name]").to_h { |field| [ field["name"], field["value"] ] }
    fields["reply[body]"] = reply_body
    [ form["action"], Rack::Utils.parse_nested_query(fields.to_query) ]
  end

  def expect_no_form_or_reply
    get team_record_path(team, record)
    expect(reply_form).to be_nil
    expect { post_reply }.not_to change(RecordEntry, :count)
    expect(response).to have_http_status(:not_found)
  end
end
