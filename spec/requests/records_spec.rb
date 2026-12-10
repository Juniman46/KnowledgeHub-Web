require "rails_helper"

RSpec.describe "チームの記録一覧", type: :request do
  let(:team) { Team.create!(name: "北浜スタジオ") }
  let(:other_team) { Team.create!(name: "南浜スタジオ") }
  let(:user) { create(:user, email_verified_at: Time.current) }
  let!(:record) { create_record(team, "フットバーの交換窓口を確認した") }

  it "手動で追加されたメンバーはアカウント画面から参加前の記録を読める" do
    team.memberships.create!(user: user, role: "member", joined_at: record.created_at + 1.day)
    other_record = create_record(other_team, "音響設備の修理を依頼した")
    sign_in
    follow_redirect!
    link = Nokogiri::HTML(response.body).at_css("a[href='#{team_records_path(team)}']")
    expect(link).to be_present

    get link["href"]
    expect(response).to redirect_to(team_welcome_path(team))
    follow_redirect!
    form = Nokogiri::HTML(response.body).at_css("form[action='#{team_welcome_path(team)}'][method='post']")
    expect(form).to be_present
    post form["action"]
    expect(response).to redirect_to(team_records_path(team))
    follow_redirect!

    expect(response).to have_http_status(:ok)
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(response.body).to include(record.title)
    expect(response.body).not_to include(other_record.title)
  end

  it "未ログインの利用者は記録一覧からログイン画面へ移動する" do
    get team_records_path(team)

    expect(response).to redirect_to(new_session_path)
    expect(response.body).not_to include(record.title)
  end

  it "登録済みでもチーム未所属なら記録を読めない" do
    sign_in

    get team_records_path(team)

    expect(response).to have_http_status(:not_found)
    expect(response.body).not_to include(record.title)
  end

  it "別チームのメンバーは対象チームの記録を読めない" do
    other_team.memberships.create!(user: user, role: "member", joined_at: 1.day.ago)
    sign_in

    get team_records_path(team)

    expect(response).to have_http_status(:not_found)
    expect(response.body).not_to include(record.title)
  end

  it "退会済みのメンバーは対象チームの記録を読めない" do
    team.memberships.create!(user: user, role: "member", joined_at: 2.days.ago, left_at: 1.day.ago)
    sign_in

    get team_records_path(team)

    expect(response).to have_http_status(:not_found)
    expect(response.body).not_to include(record.title)
  end

  context "所属メンバーがすべての記録を開くとき" do
    let(:consultation) { create_record(team, "アロマ容器のふたが閉まらない", created_at: 6.days.ago) }
    let(:completed) { create_record(team, "カウンセリング予約の振替案内", status: "completed", created_at: 7.days.ago) }

    before do
      team.memberships.create!(user: user, role: "member", joined_at: 1.day.ago, welcome_seen_at: Time.current)
      consultation.record_categories.create!(category: Category.find_or_create_by!(name: "設備・備品"), is_primary: true)
      completed.record_categories.create!(category: Category.find_or_create_by!(name: "お客様対応"), is_primary: true)
      add_entry(consultation, "original", "ふたが浮いて中身が漏れます。")
      add_entry(completed, "original", "時間変更の希望が届きました。")
      add_entry(completed, "outcome", "空き枠を確認し、振替先を案内した。")
      record.update!(updated_at: 3.days.ago)
      consultation.update!(updated_at: 2.days.ago)
      completed.update!(updated_at: 1.day.ago)
      sign_in
    end

    it "すべての記録を更新順で表示し、相談と完結の状態や一言を読み分けられる" do
      get team_records_path(team)

      expect(link_to_text("すべて")["aria-current"]).to be_present
      expect(page_html.at_css(".records-sort [aria-current='true']").text.strip).to eq("更新順")
      expect(card_titles).to eq([ completed.title, consultation.title, record.title ])

      completed_card, consultation_card = page_html.css(".record-card").first(2)
      expect(completed_card.text).to include("お客様対応", "完結済み", "空き枠を確認し、振替先を案内した。")
      expect(completed_card.text).not_to include("結果の記録待ち")
      expect(consultation_card.text).to include("設備・備品", "相談中", "結果の記録待ち", "ふたが浮いて中身が漏れます。")
    end

    it "表題順に切り替え、更新順に戻せる" do
      get team_records_path(team)
      title_order_path = team_records_path(team, sort: "title")
      title_order_link = page_html.at_css("a[href='#{title_order_path}']")
      expect(title_order_link.text.strip).to eq("表題順")

      get title_order_link["href"]
      expect(page_html.at_css(".records-sort [aria-current='true']").text.strip).to eq("表題順")
      expect(card_titles).to eq([ consultation.title, completed.title, record.title ])

      updated_order_link = page_html.css("a").find { |link| link.text.strip == "更新順" }
      get updated_order_link["href"]
      expect(card_titles).to eq([ completed.title, consultation.title, record.title ])
    end

    it "未対応の並び順は更新順で表示する" do
      get team_records_path(team, sort: "unknown")

      expect(page_html.at_css(".records-sort [aria-current='true']").text.strip).to eq("更新順")
      expect(card_titles).to eq([ completed.title, consultation.title, record.title ])
    end

    it "保存済みの追記だけを一覧の開閉欄に表示する" do
      add_entry(completed, "addendum", "翌月からは予約台帳でも確認できる。")

      get team_records_path(team)

      completed_card, consultation_card = page_html.css(".record-card").first(2)
      addenda = completed_card.at_css("details")
      expect(addenda.at_css("summary").text).to include("追記1件を見る", "追記1件を閉じる")
      expect(addenda.text).to include("翌月からは予約台帳でも確認できる。")
      expect(addenda["open"]).to be_nil
      expect(consultation_card.at_css("details")).to be_nil
    end
  end

  context "共通カテゴリで一覧を絞るとき" do
    let(:equipment) { Category.find_or_create_by!(name: "設備・備品") }
    let(:customer) { Category.find_or_create_by!(name: "お客様対応") }
    let(:customer_record) { create_record(team, "予約変更の相談") }

    before do
      team.memberships.create!(user: user, role: "member", joined_at: 1.day.ago, welcome_seen_at: Time.current)
      record.record_categories.create!(category: equipment, is_primary: true)
      customer_record.record_categories.create!(category: customer, is_primary: true)
      other_record = create_record(other_team, "別チームの交換窓口")
      other_record.record_categories.create!(category: equipment, is_primary: true)
      sign_in
    end

    it "カテゴリを選ぶと同じチームの該当する1件だけが表示され、すべてで2件に戻る" do
      get team_records_path(team)

      get link_to_text(equipment.name)["href"]
      expect(card_titles).to eq([ record.title ])
      expect(link_to_text(equipment.name)["aria-current"]).to be_present

      get link_to_text(customer.name)["href"]
      expect(card_titles).to eq([ customer_record.title ])

      get link_to_text("すべて")["href"]
      expect(card_titles).to contain_exactly(record.title, customer_record.title)
    end

    it "追加されたカテゴリからも同じ記録にたどれ、一覧に重複しない" do
      record.record_categories.create!(category: customer, is_primary: false)
      get team_records_path(team)
      get link_to_text(customer.name)["href"]
      expect(card_titles).to contain_exactly(record.title, customer_record.title)

      get link_to_text(equipment.name)["href"]
      expect(card_titles).to eq([ record.title ])
    end

    it "選んだカテゴリと並び順で詳細を開き、同じ一覧に戻れる" do
      get team_records_path(team)
      get link_to_text("表題順")["href"]
      get link_to_text(equipment.name)["href"]
      expect(page_html.at_css(".records-sort [aria-current='true']").text.strip).to eq("表題順")
      get link_to_text(record.title)["href"]
      get link_to_text("チームの記録に戻る")["href"]

      expect(card_titles).to eq([ record.title ])
      expect(page_html.at_css(".records-sort [aria-current='true']").text.strip).to eq("表題順")
      get link_to_text("更新順")["href"]
      expect(card_titles).to eq([ record.title ])
    end

    it "選択したカテゴリからは相談フォームに引き継ぎ、すべてからは投稿者が選べる" do
      get team_records_path(team)
      get link_to_text(equipment.name)["href"]
      get link_to_text("みんなに聞く")["href"]
      select = page_html.at_css("select[name='consultation[category_id]']")
      expect(select.at_css("option[selected]")["value"]).to eq(equipment.id.to_s)
      expect(select.text).to include(customer.name)

      get link_to_text("チームの記録に戻る")["href"]
      expect(card_titles).to eq([ record.title ])
      get link_to_text("すべて")["href"]
      get link_to_text("みんなに聞く")["href"]
      select = page_html.at_css("select[name='consultation[category_id]']")
      expect(select.css("option[selected]").map { |option| option["value"] }.compact_blank).to be_empty
      expect(select.text).to include("選んでください", equipment.name, customer.name)
    end

    it "記録がない共通カテゴリも選べて、そのカテゴリから相談を始められる" do
      empty_category = Category.create!(name: "その他の相談")
      get team_records_path(team)
      get link_to_text(empty_category.name)["href"]

      expect(card_titles).to be_empty
      expect(response.body).to include("このカテゴリの記録はまだありません。")
      get link_to_text("みんなに聞く")["href"]
      expect(page_html.at_css("select option[selected]")["value"]).to eq(empty_category.id.to_s)
    end

    it "存在しないカテゴリや不正な形式では所属チームの「すべて」に戻る" do
      [ -1, "#{equipment.id}invalid" ].each do |invalid_id|
        get team_records_path(team), params: { category_id: invalid_id }

        expect(response).to have_http_status(:ok)
        expect(card_titles).to contain_exactly(record.title, customer_record.title)
        expect(link_to_text("すべて")["aria-current"]).to be_present
      end
    end
  end

  context "相談と共有の入口" do
    let(:entrances) do
      { "みんなに聞く" => ask_team_records_path(team), "みんなに共有する" => share_team_records_path(team) }
    end

    it "一覧から両方の入口を開いて、一覧に戻れる" do
      team.memberships.create!(user: user, role: "member", joined_at: 1.day.ago, welcome_seen_at: Time.current)
      sign_in
      get team_records_path(team)
      list = page_html

      entrances.each do |label, path|
        link = list.at_css("a[href='#{path}']")
        expect(link.text.strip).to eq(label)
        get link["href"]

        expect(response).to have_http_status(:ok)
        expect(response.headers["Cache-Control"]).to include("no-store")
        expect(page_html.at_css("h1").text.strip).to eq(label)
        expect(page_html.at_css("a[href='#{team_records_path(team)}']")).to be_present
      end
    end

    it "未ログインでは両方の入口からログイン画面へ移動する" do
      entrances.each_value do |path|
        get path

        expect(response).to redirect_to(new_session_path)
      end
    end

    it "別チーム所属で対象チームを退会済みの利用者はどちらの入口も開けない" do
      other_team.memberships.create!(user: user, role: "member", joined_at: 1.day.ago)
      team.memberships.create!(user: user, role: "member", joined_at: 2.days.ago, left_at: 1.day.ago)
      sign_in

      entrances.each_value do |path|
        get path

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  def sign_in
    post session_path, params: { email: user.email, password: user.password }
    expect(response).to redirect_to(account_path)
  end

  def create_record(team, title, **attributes)
    author = team.memberships.create!(user: create(:user), role: "member", joined_at: 2.weeks.ago)
    team.records.create!(opened_by_membership: author, title: title, origin: "consultation", status: "open",
                         created_at: 1.week.ago, **attributes)
  end

  def add_entry(record, kind, body)
    author = record.opened_by_membership
    entry = record.record_entries.create!(kind: kind, author_membership: author, author_name: author.user.display_name,
                                          published_at: record.created_at)
    entry.entry_versions.create!(version_no: 1, body: body, editor_membership: author)
  end

  def page_html
    Nokogiri::HTML(response.body)
  end

  def link_to_text(label)
    page_html.css("a").find { |link| link.text.strip == label }
  end

  def card_titles
    page_html.css(".record-card h2").map { |heading| heading.text.strip }
  end
end
