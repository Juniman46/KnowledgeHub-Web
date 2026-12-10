require "rails_helper"

RSpec.describe "複数のメンバーで記録を残して読み返す", type: :request do
  let(:team) { Team.create!(name: "記録の通し確認チーム") }
  let(:category) { Category.find_or_create_by!(name: "設備・備品") }
  let(:author) { create(:user, display_name: "相談担当", email_verified_at: Time.current) }
  let(:colleague) { create(:user, display_name: "案内担当", email_verified_at: Time.current) }
  let(:title) { "備品の交換窓口" }
  let(:question) { "交換窓口を確認したいです。" }
  let(:advice) { "購入店に型番を伝えてみてください。" }
  let(:result) { "購入店に問い合わせて交換窓口が分かりました。部品は未交換です。" }
  let(:experience) { "案内された窓口に型番を伝えると部品が届きました。" }

  before { join(team, author) }

  it "相談者が投稿し、仲間の返信を読んで完結すると、仲間も同じ相談・返信・結果を読み返せる" do
    join(team, colleague)
    writer = sign_in(author)
    reader = sign_in(colleague)
    publish(writer, "みんなに聞く", "投稿内容を確認", "この内容で投稿する",
            consultation: { category_id: category.id, title: title, body: question })

    open_record(reader)
    submit(reader, "返信する", reply: { body: advice })
    expect(reader.response).to have_http_status(:see_other)
    open_record(writer)
    expect(section_text(writer, "仲間の返信")).to include(colleague.display_name, advice)
    follow_link(writer, "対応結果を記録する")
    submit(writer, "対応結果を確定して相談を完結する", outcome: { body: result })
    expect(writer.response).to have_http_status(:see_other)

    open_record(reader)
    expect(team.records.sole).to have_attributes(origin: "consultation", status: "completed")
    expect(section_text(reader, "相談の原文")).to include(author.display_name, question)
    expect(section_text(reader, "仲間の返信")).to include(colleague.display_name, advice)
    expect(section_text(reader, "対応結果")).to include(author.display_name, result)
  end

  it "直接共有された結果に後から参加した仲間が追記し、別チームのメンバーには詳細が見えない" do
    writer = sign_in(author)
    publish(writer, "みんなに共有する", "共有内容を確認", "この内容で共有する",
            direct_share: { category_id: category.id, title: title, body: result })
    record = team.records.sole
    expect(record).to have_attributes(origin: "direct_share", status: "completed")
    original = section_text(writer, "対応結果")
    expect(original).to include(author.display_name, result)
    expect(join(team, colleague).joined_at).to be > record.outcome_entry.published_at

    reader = sign_in(colleague)
    open_record(reader)
    submit(reader, "追記を保存する", addendum: { body: experience })
    expect(reader.response).to have_http_status(:see_other)
    open_record(writer)
    expect(record.reload.addenda.size).to eq(1)
    expect(section_text(writer, "対応結果")).to eq(original)
    expect(section_text(writer, "仲間の追記")).to include(colleague.display_name, experience)
    expect_other_team_cannot_read(record)
  end

  def join(group, account)
    group.memberships.create!(user: account, role: "member", joined_at: Time.current, welcome_seen_at: Time.current)
  end

  def sign_in(account)
    actor = ActionDispatch::Integration::Session.new(Rails.application)
    actor.post session_path, params: { email: account.email, password: account.password }
    expect(actor.response).to have_http_status(:redirect)
    expect(URI.parse(actor.response.location).path).to eq(account_path)
    actor
  end

  def document(actor)
    Nokogiri::HTML(actor.response.body)
  end

  def follow_link(actor, label)
    link = document(actor).css("a").find { |element| element.text.strip == label }
    expect(link).to be_present
    actor.get link["href"]
    expect(actor.response).to have_http_status(:ok)
  end

  def submit(actor, button, fields = {})
    form = document(actor).at_css("input[type='submit'][value='#{button}']").ancestors("form").first
    inputs = form.css("input[type='hidden'][name]").to_h { |field| [ field["name"], field["value"] ] }
    params = Rack::Utils.parse_nested_query(inputs.to_query).deep_merge(fields.deep_stringify_keys)
    actor.post form["action"], params: params
  end

  def publish(actor, entry_link, preview, confirm, fields)
    actor.get team_records_path(team)
    follow_link(actor, entry_link)
    submit(actor, preview, fields)
    expect(actor.response).to have_http_status(:ok)
    submit(actor, confirm)
    expect(actor.response).to have_http_status(:see_other)
    actor.follow_redirect!
    expect(actor.response).to have_http_status(:ok)
  end

  def open_record(actor)
    actor.get team_records_path(team)
    follow_link(actor, title)
  end

  def section_text(actor, heading)
    document(actor).css("section").find { |section| section.at_css("h2")&.text == heading }.text.strip
  end

  def expect_other_team_cannot_read(record)
    other_team = Team.create!(name: "別の現場")
    other_user = create(:user, email_verified_at: Time.current)
    join(other_team, other_user)
    outsider = sign_in(other_user)
    [ team, other_team ].each do |group|
      expect_hidden(outsider, team_record_path(group, record))
    end
  end

  def expect_hidden(actor, path)
    actor.get path
    expect(actor.response).to have_http_status(:not_found)
    expect(actor.response.body).not_to include(result, experience)
  end
end
