require "rails_helper"

RSpec.describe "相談を経ずにチームに共有する", type: :request do
  let(:team) { Team.create!(name: "受付チーム") }
  let(:other_team) { Team.create!(name: "別のチーム") }
  let(:user) { create(:user, email_verified_at: Time.current) }
  let!(:member) { join(team, user) }
  let!(:category) { Category.find_or_create_by!(name: "設備・備品") }
  let(:title) { "時計の電池交換" }
  let(:body) { "予備の電池を入れました。\n時計が動きました。" }

  before { log_in(user) }

  it "一覧から共有画面を開き、主カテゴリ・表題・共有内容を保存前に確認して修正できる" do
    open_from_list(sort: "title")
    expect(html.css("label").map { |label| label.text.strip }).to include("主カテゴリ", "一覧の表題", "共有内容")
    expect(html.at_css("select option[value='#{category.id}']").text.strip).to eq(category.name)
    input = form_input
    expect { preview(input, sort: "title") }.not_to change(Record, :count)
    expect(html.at_css("main").text).to include(category.name, title, body)
    expect(html.at_css("h3").text).to eq("共有内容")

    back = form_for_button("戻って修正")
    fields = back.css("input[type='hidden']").to_h { |field| [ field["name"], field["value"] ] }
    expect do
      post back["action"], params: Rack::Utils.parse_nested_query(fields.to_query).merge("edit" => "1")
    end.not_to change(Record, :count)
    expect(html.at_css("select option[selected]")["value"]).to eq(category.id.to_s)
    expect(html.at_css("input[name='direct_share[title]']")["value"]).to eq(title)
    expect(html.at_css("textarea").text.delete_prefix("\n")).to eq(body)
    expect(form_input[:submission_key]).to eq(input[:submission_key])

    token = preview(form_input.merge(body: "交換後、翌日も時計は動いています。"), sort: "title")
    publish(token, sort: "title")
    expect(flash[:notice]).to eq("チームに共有しました。")
    expect(response).to redirect_to(team_record_path(team, team.records.sole, sort: "title"))
    expect(team.records.sole.original_entry.latest_version.body).to eq("交換後、翌日も時計は動いています。")
  end

  it "同じ確定操作の再送でも、本人の原文と掲載文を一つの完結済み記録に保存する" do
    token = confirmed_share
    expect { 2.times { publish(token) } }
      .to change(Record, :count).by(1).and change(RecordCategory, :count).by(1)
      .and change(RecordEntry, :count).by(2).and change(EntryVersion, :count).by(2)
    saved = team.records.sole
    expect(saved).to have_attributes(origin: "direct_share", status: "completed", opened_by_membership: member,
                                     title: title, primary_category: category)
    expect(saved.replies).to be_empty
    [ saved.original_entry, saved.outcome_entry ].each do |entry|
      expect(entry).to have_attributes(author_name: user.display_name, author_membership: member)
      expect(entry.entry_versions.sole).to have_attributes(version_no: 1, body: body, editor_membership: member)
    end
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(team_record_path(team, saved))
  end

  context "追加カテゴリを指定して共有するとき" do
    let!(:customer) { Category.find_or_create_by!(name: "お客様対応") }
    let!(:safety) { Category.find_or_create_by!(name: "安全確認") }

    it "複数の追加カテゴリを選んで確認し、入力に戻っても選択が残る" do
      open_from_list
      selector = "input[type='checkbox'][name='direct_share[additional_category_ids][]']"
      options = html.css(selector).map { |field| field["value"] }
      expect(options).to include(customer.id.to_s, safety.id.to_s)
      preview(form_input.merge(additional_category_ids: [ customer.id, safety.id ]))
      expect(html.at_css("main").text).to include(category.name, customer.name, safety.name)

      back = form_for_button("戻って修正")
      hidden = back.css("input[type='hidden'][name]").map { |field| [ field["name"], field["value"] ] }
      post back["action"], params: Rack::Utils.parse_nested_query(URI.encode_www_form(hidden)).merge(edit: "1")
      expect(html.css("#{selector}[checked]").map { |field| field["value"] })
        .to contain_exactly(customer.id.to_s, safety.id.to_s)
    end

    it "二重選択や再送でも、主・追加カテゴリのどちらからも同じ記録と追記を開ける" do
      open_from_list
      input = form_input.merge(category_id: "0#{category.id}",
                               additional_category_ids: [ category.id, customer.id, customer.id ])
      token = preview(input)
      expect { 2.times { publish(token) } }.to change(Record, :count).by(1).and change(RecordCategory, :count).by(2)
      saved = team.records.sole
      expect(saved.primary_category).to eq(category)
      addendum = { body: "同じ窓口でした。", submission_key: SecureRandom.uuid }
      post team_record_addenda_path(team, saved), params: { addendum: addendum }
      expect(response).to have_http_status(:see_other)

      [ category, customer ].each do |choice|
        get team_records_path(team, category_id: choice.id)
        expect(html.css(".record-card h2 a").map(&:text)).to eq([ title ])
        link = html.at_css(".record-card h2 a")["href"]
        expect(URI.parse(link).path).to eq(team_record_path(team, saved))
        get link
        expect(html.at_css("main").text).to include(body, "同じ窓口でした。")
      end
    end

    it "同じ受付番号で追加カテゴリだけを変えた場合、先に保存した関連を保持する" do
      open_from_list
      input = form_input
      first = preview(input.merge(additional_category_ids: [ customer.id ]))
      second = preview(input.merge(additional_category_ids: [ safety.id ]))
      publish(first)
      publish(second)
      expect(response).to have_http_status(:conflict)
      expect(team.records.sole.categories).to contain_exactly(category, customer)
    end

    it "確認後に追加カテゴリがなくなった場合は関連を含めて何も保存しない" do
      open_from_list
      token = preview(form_input.merge(additional_category_ids: [ customer.id ]))
      customer.destroy!
      expect { publish(token) }.not_to change(Record, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(html.at_css("textarea").text.delete_prefix("\n")).to eq(body)
    end

    it "追加カテゴリ導入前の確認情報でも主カテゴリだけで共有できる" do
      open_from_list
      fields = form_input.stringify_keys.merge("membership_id" => member.id)
      publish(Rails.application.message_verifier(:direct_share).generate(fields))
      expect(response).to have_http_status(:see_other)
      expect(team.records.sole.categories).to contain_exactly(category)
    end
  end

  it "同じチームの仲間が一覧から共有を開くと本文は一度だけ表示され、相談・返信の欄はない" do
    publish(confirmed_share)
    reader = create(:user, email_verified_at: Time.current)
    join(team, reader)
    delete session_path
    log_in(reader)
    get team_records_path(team)
    card = html.at_css(".record-card")
    expect(card.text).to include(category.name, title, body, user.display_name)
    expect(card.at_css(".record-status").text.strip).to eq("共有")
    expect(card.at_css(".record-result-label").text.strip).to eq("共有内容")
    get card.at_css("h2 a")["href"]
    expect(response).to have_http_status(:ok)
    expect(html.at_css("main").text.scan(body).size).to eq(1)
    expect(html.at_css(".record-status").text.strip).to eq("共有")
    expect(html.css("h2").map { |heading| heading.text.strip }).to eq([ "共有内容" ])
  end

  it "先に確定した内容と異なる確認画面を同じ受付番号で送っても上書きせず、再入力できる" do
    open_from_list
    input = form_input
    first = preview(input)
    second = preview(input.merge(body: "別の対応結果"))
    publish(first)
    expect { publish(second) }.not_to change(Record, :count)
    expect(response).to have_http_status(:conflict)
    expect(team.records.sole.outcome_entry.latest_version.body).to eq(body)
    expect(html.at_css("textarea").text.delete_prefix("\n")).to eq("別の対応結果")
    expect(form_input[:submission_key]).not_to eq(input[:submission_key])
  end

  it "別々に開いた入力画面から同じ本文を意図して共有した場合はそれぞれ保存する" do
    publish(confirmed_share)
    token = confirmed_share
    expect { publish(token) }.to change(Record, :count).by(1)
  end

  { category_id: -1, title: " ", body: " \n " }.each do |field, invalid|
    it "#{field}が不正な入力は確認画面へ進まず、保存せずに修正できる" do
      open_from_list
      input = form_input.merge(field => invalid)
      expect do
        post confirm_share_team_records_path(team), params: { direct_share: input }
      end.not_to change(Record, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(html.at_css("[role='alert']").text.strip).to be_present
      expect(html.at_css("[role='alert']").text).to include("共有内容") if field == :body
      expect(form_button("共有内容を確認")).to be_present
      expect(html.at_css("input[name='confirmation']")).to be_nil
    end
  end

  it "確認を経ずに確定したり壊れた確認情報を送ったりしても記録を作らない" do
    token = confirmed_share
    [ nil, "#{token}-invalid" ].each do |invalid|
      expect { publish(invalid) }.not_to change(Record, :count)
      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  it "共有時に送られた追加の本文よりも、確認画面で表示した原文を保存する" do
    token = confirmed_share
    post publish_share_team_records_path(team), params: { confirmation: token, direct_share: { body: "別本文" } }
    expect(team.records.sole.outcome_entry.latest_version.body).to eq(body)
  end

  it "相談投稿の確認情報と直接共有の確認情報を取り違えても保存されない" do
    token = confirmed_share
    expect { post consult_team_records_path(team), params: { confirmation: token } }.not_to change(Record, :count)
    expect(response).to have_http_status(:unprocessable_content)
    consultation = { category_id: category.id, title: title, body: body }
    post confirm_team_records_path(team), params: { consultation: consultation }
    consultation_token = html.at_css("input[name='confirmation']")["value"]
    expect { publish(consultation_token) }.not_to change(Record, :count)
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "確認情報は本人の所属に限定され、別の所属や別の利用者では確定できない" do
    token = confirmed_share
    join(other_team, user)
    expect { publish(token, group: other_team) }.not_to change(Record, :count)
    expect(response).to have_http_status(:unprocessable_content)
    colleague = create(:user, email_verified_at: Time.current)
    join(team, colleague)
    delete session_path
    log_in(colleague)
    expect { publish(token) }.not_to change(Record, :count)
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "確認後に退会した場合と所属のないチームへの確定はいずれも拒否する" do
    token = confirmed_share
    member.update!(left_at: Time.current)
    [ team, other_team ].each do |group|
      expect { publish(token, group: group) }.not_to change(Record, :count)
      expect(response).to have_http_status(:not_found)
    end
  end

  it "初回案内を未確認の所属は確認・確定の前に歓迎画面へ移る" do
    token = confirmed_share
    member.update!(welcome_seen_at: nil)
    post confirm_share_team_records_path(team)
    expect(response).to redirect_to(team_welcome_path(team))
    expect { publish(token) }.not_to change(Record, :count)
    expect(response).to redirect_to(team_welcome_path(team))
  end

  it "未ログインの利用者は確認・確定の前にログイン画面へ移る" do
    token = confirmed_share
    delete session_path
    post confirm_share_team_records_path(team)
    expect(response).to redirect_to(new_session_path)
    expect { publish(token) }.not_to change(Record, :count)
    expect(response).to redirect_to(new_session_path)
  end

  def html
    Nokogiri::HTML(response.body)
  end

  def open_from_list(sort: nil)
    get team_records_path(team, sort: sort)
    link = html.css("a").find { |item| item.text.strip == "みんなに共有する" }
    expect(link["href"]).to eq(share_team_records_path(team, sort: sort))
    get link["href"]
  end

  def form_button(label)
    html.css("button, input[type='submit']").find { |button| [ button.text.strip, button["value"] ].include?(label) }
  end

  def form_for_button(label)
    form_button(label).ancestors("form").first
  end

  def form_input
    { category_id: category.id, title: title, body: body,
      submission_key: html.at_css("input[name='direct_share[submission_key]']")["value"] }
  end

  def preview(input, sort: nil)
    post confirm_share_team_records_path(team, sort: sort), params: { direct_share: input }
    expect(response).to have_http_status(:ok)
    form = form_for_button("この内容で共有する")
    expect(form["action"]).to eq(publish_share_team_records_path(team, sort: sort))
    form.at_css("input[name='confirmation']")["value"]
  end

  def confirmed_share
    open_from_list
    expect(form_for_button("共有内容を確認")["action"]).to eq(confirm_share_team_records_path(team))
    preview(form_input)
  end

  def publish(token, sort: nil, group: team)
    post publish_share_team_records_path(group, sort: sort), params: { confirmation: token }
  end

  def join(group, account)
    group.memberships.create!(user: account, role: "member", joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end

  def log_in(account)
    post session_path, params: { email: account.email, password: account.password }
    expect(response).to redirect_to(account_path)
  end
end
