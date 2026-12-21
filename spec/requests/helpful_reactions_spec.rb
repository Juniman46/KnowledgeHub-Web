require "rails_helper"

RSpec.describe "相談の「助かった」と共有の「いいね」", type: :request do
  let(:team) { Team.create!(name: "備品チーム") }
  let(:author) { join(team) }
  let(:reader) { join(team) }
  let(:record) { create_record(author) }
  let(:outcome) { publish(record, "outcome", "交換窓口が分かりました。") }
  let(:first_note) { publish(record, "addendum", "交換部品が届きました。") }
  let(:second_note) { publish(record, "addendum", "交換作業が済みました。") }
  let(:category) { Category.find_or_create_by!(name: "設備・備品") }
  let(:filters) { { category_id: category.id, q: "交換窓口", sort: "title" } }

  before { sign_in(reader) }

  it "保存済みの結果と各追記に同じ所属から別々に反応でき、再送しても各1件で一覧の合計と一致する" do
    entries = [ outcome, first_note, second_note ]
    record.record_categories.create!(category: category, is_primary: true)
    get team_record_path(team, record, filters)
    detail = html
    entries.each do |entry|
      form = detail.at_css("#helpful_record_entry_#{entry.id} form")
      expect(form.at_css("button").text.strip).to eq("助かった")
      expect(form["action"]).to eq(reaction_path(entry, filters))
      expect { 2.times { post reaction_path(entry, filters) } }.to change(HelpfulReaction, :count).by(1)
    end
    expect(response).to have_http_status(:see_other)
    follow_redirect!
    entries.each { |entry| expect_control(entry, count: 1, selected: true) }
    expect(reaction_box(outcome).at_css("button").text.strip).to eq("助かったを取り消す")
    back = html.css("a").find { |link| link.text.strip == "チームの記録に戻る" }
    expect(back["href"]).to eq(team_records_path(team, filters.merge(anchor: "record_#{record.id}")))
    get back["href"]
    expect_total(record, 3)
  end

  it "一覧の対応結果に直接反応し、再送しても重複せず、追加・取消後は同じ絞り込みとカード位置に戻る" do
    record.record_categories.create!(category: category, is_primary: true)
    HelpfulReaction.create!(record_entry: outcome, membership: author)
    HelpfulReaction.create!(record_entry: first_note, membership: reader)
    location = team_records_path(team, filters.merge(anchor: "record_#{record.id}"))
    get team_records_path(team, filters)
    expect_control(outcome, count: 1, selected: false)
    expect_control(first_note, count: 1, selected: true)
    form = reaction_box(outcome).at_css("form")
    expect(form["action"]).to eq(reaction_path(outcome, filters.merge(from: "list")))
    expect { 2.times { post form["action"] } }.to change(HelpfulReaction, :count).by(1)
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(location)
    follow_redirect!
    expect_control(outcome, count: 2, selected: true)
    expect_total(record, 3)
    undo = reaction_box(outcome).at_css("form")
    expect(undo.at_css("button").text.strip).to eq("取り消す")
    expect(undo.at_css("input[name='_method']")["value"]).to eq("delete")
    expect { 2.times { delete undo["action"] } }.to change(HelpfulReaction, :count).by(-1)
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(location)
    follow_redirect!
    expect_control(outcome, count: 1, selected: false)
    expect_control(first_note, count: 1, selected: true)
    expect_total(record, 2)
  end

  it "一覧で開いた追記にだけ反応し、対応結果と他の追記の状態を保つ" do
    HelpfulReaction.create!(record_entry: outcome, membership: reader)
    HelpfulReaction.create!(record_entry: second_note, membership: author)
    path = reaction_path(first_note, from: "list")
    get team_records_path(team)
    form = html.at_css(".record-addenda #helpful_record_entry_#{first_note.id} form")
    expect(form["action"]).to eq(path)
    post form["action"]
    expect(response).to redirect_to(team_records_path(team, anchor: "record_#{record.id}"))
    follow_redirect!
    expect_control(outcome, count: 1, selected: true)
    expect_control(first_note, count: 1, selected: true)
    expect_control(second_note, count: 1, selected: false)
    expect_total(record, 3)
  end

  it "一覧のTurbo送信は同じカードの反応と合計だけを最新の内訳に差し替える" do
    headers = { "ACCEPT" => "text/vnd.turbo-stream.html" }
    path = reaction_path(outcome, filters.merge(from: "list"))
    first_note
    get team_records_path(team)
    expect_control(first_note, count: 0, selected: false)
    HelpfulReaction.create!(record_entry: first_note, membership: author)
    post path, headers: headers
    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(html.css("turbo-stream").map { |stream| [ stream["action"], stream["target"] ] }).to contain_exactly(
      [ "replace", "helpful_record_entry_#{outcome.id}" ],
      [ "replace", "helpful_record_entry_#{first_note.id}" ],
      [ "replace", "helpful_total_record_#{record.id}" ]
    )
    expect_control(outcome, count: 1, selected: true)
    expect_control(first_note, count: 1, selected: false)
    expect(reaction_box(outcome).at_css("form")["action"]).to eq(path)
    expect(html.at_css(".record-helpful-total").text.strip).to eq("「助かった」合計 2件（追記分を含む）")
    delete path, headers: headers
    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect_control(outcome, count: 0, selected: false)
    expect(html.at_css(".record-helpful-total").text.strip).to eq("「助かった」合計 1件（追記分を含む）")
  end

  it "同じ所属・同じ対象への重複をデータベースでも防ぐ" do
    post reaction_path(outcome)
    duplicate = { membership_id: reader.id, record_entry_id: outcome.id }
    expect do
      HelpfulReaction.transaction(requires_new: true) { HelpfulReaction.insert_all!([ duplicate ]) }
    end.to raise_error(ActiveRecord::RecordNotUnique)
    expect(HelpfulReaction.count).to eq(1)
  end

  it "自分の追記への反応を取り消すと、別の追記、元の結果、同じ追記への他の所属の反応が残る" do
    [ outcome, first_note, second_note ].each { |entry| post reaction_path(entry) }
    delete session_path
    sign_in(author)
    post reaction_path(first_note)
    delete session_path
    sign_in(reader)
    get team_record_path(team, record)
    expect_control(first_note, count: 2, selected: true)
    expect { 2.times { delete reaction_path(first_note) } }.to change(HelpfulReaction, :count).by(-1)
    follow_redirect!
    expect_control(outcome, count: 1, selected: true)
    expect_control(first_note, count: 1, selected: false)
    expect_control(second_note, count: 1, selected: true)
    expect(HelpfulReaction.where(record_entry_id: first_note.id).sole.membership_id).to eq(author.id)
    other = create_record(author)
    get team_records_path(team)
    expect_total(record, 3)
    expect_total(other, 0)
  end

  it "共有内容とコメントの「いいね」を別々に付けて取り消し、相談の「助かった」とは別に集計する" do
    record.update!(origin: "direct_share")
    [ outcome, first_note ].each do |entry|
      expect { 2.times { post reaction_path(entry) } }.to change(HelpfulReaction, :count).by(1)
      follow_redirect!
      expect(html.at_css("[role='status']").text).to eq("「いいね」を付けました。")
      expect_control(entry, count: 1, selected: true, label: "いいね")
      expect(reaction_box(entry).at_css("button").text.strip).to eq("取り消す")
    end
    other = create_record(author)
    get team_records_path(team)
    expect_total(other, 0)
    expect_total(record, 2)
    delete reaction_path(first_note, from: "list")
    follow_redirect!
    expect(html.at_css("[role='status']").text).to eq("「いいね」を取り消しました。")
    expect_control(first_note, count: 0, selected: false, label: "いいね")
    expect_control(outcome, count: 1, selected: true, label: "いいね")
    expect_total(record, 1)
  end

  it "一覧のTurbo送信は共有のコメントへの反応と合計を「いいね」のまま更新する" do
    record.update!(origin: "direct_share")
    HelpfulReaction.create!(record_entry: outcome, membership: author)
    headers = { "ACCEPT" => "text/vnd.turbo-stream.html" }
    path = reaction_path(first_note, from: "list")
    post path, headers: headers
    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(html.css("turbo-stream").map { |stream| stream["target"] }).to eq(
      [ "helpful_record_entry_#{first_note.id}", "helpful_total_record_#{record.id}" ]
    )
    expect_control(first_note, count: 1, selected: true, label: "いいね")
    expect(html.at_css(".record-helpful-total").text.strip).to eq("「いいね」合計 2件（コメント分を含む）")
    delete path, headers: headers
    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect_control(first_note, count: 0, selected: false, label: "いいね")
    expect(html.at_css(".record-helpful-total").text.strip).to eq("「いいね」合計 1件（コメント分を含む）")
  end

  it "共有の詳細では付け外しした対象だけを更新し、読み上げ用の名前と件数を保つ" do
    record.update!(origin: "direct_share")
    [ outcome, first_note, second_note ].each do |entry|
      HelpfulReaction.create!(record_entry: entry, membership: author)
    end
    headers = { "ACCEPT" => "text/vnd.turbo-stream.html" }
    path = reaction_path(first_note, filters)
    target = "helpful_record_entry_#{first_note.id}"

    post path, headers: headers
    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(html.css("turbo-stream").map { |stream| stream["target"] }).to eq([ target ])
    expect(html.at_css("turbo-stream")["method"]).to eq("morph")
    expect_control(first_note, count: 2, selected: true, label: "いいね")
    expect(reaction_box(first_note).at_css("button").text.strip).to eq("取り消す")
    expect(reaction_box(first_note).at_css(".record-helpful-count")["aria-live"]).to eq("polite")
    expect(reaction_box(first_note).at_css("form")["action"]).to eq(path)

    delete path, headers: headers
    expect(html.css("turbo-stream").map { |stream| stream["target"] }).to eq([ target ])
    expect_control(first_note, count: 1, selected: false, label: "いいね")
    expect(HelpfulReaction.where(record_entry: [ outcome, second_note ]).count).to eq(2)
  end

  it "共有のコメントをHTMLで操作したとき、絞り込みと操作した位置を保つ" do
    record.update!(origin: "direct_share")
    record.record_categories.create!(category: category, is_primary: true)
    post reaction_path(first_note, filters)
    detail_options = filters.merge(anchor: "helpful_record_entry_#{first_note.id}")
    expect(response).to redirect_to(team_record_path(team, record, detail_options))

    delete reaction_path(first_note, filters.merge(from: "list"))
    list_options = filters.merge(open_comment: first_note.id, anchor: "comment_record_entry_#{first_note.id}")
    expect(response).to redirect_to(team_records_path(team, list_options))
    follow_redirect!
    expect(html.at_css("details[open] ##{list_options[:anchor]}")).to be_present
    expect_control(first_note, count: 0, selected: false, label: "いいね")
  end

  it "体験の共有では本文とコメントを区別し、Turboの付け外しで内訳と合計を更新する" do
    trial = sign_in_to_trial
    share = trial.trial_sample("tidy")
    post_entry = share.outcome_entry
    headers = { "ACCEPT" => "text/vnd.turbo-stream.html" }
    path = team_record_entry_helpful_reaction_path(trial, share, post_entry, from: "list")

    get team_records_path(trial)
    expect_share_reactions(post_entry, count: 4, total: 6)
    comment = share.addenda.find_by!(author_name: "Candy")
    expect(reaction_box(comment).at_css(".record-helpful-count").text.strip).to eq("このコメントへのいいね 2件")

    post path, headers: headers
    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect_share_reactions(post_entry, count: 5, total: 7)
    expect(html.at_css("turbo-stream[target='helpful_total_record_#{share.id}']")["method"]).to eq("morph")
    delete path, headers: headers
    expect_share_reactions(post_entry, count: 4, total: 6)
  end

  it "原文・返信・対応メモ、相談中の結果と追記には操作欄を表示せず、直接指定しても受け付けない" do
    ineligible = %w[original reply progress].map { |kind| publish(record, kind, kind) }
    get team_record_path(team, record)
    expect(html.css(".record-helpful")).to be_empty
    ineligible.each { |entry| expect_hidden(reaction_path(entry)) }
    record.update!(status: "open")
    [ outcome, first_note ].each { |entry| expect_hidden(reaction_path(entry)) }
    get team_records_path(team)
    expect(html.css(".record-helpful")).to be_empty
    get team_record_path(team, record)
    expect(html.css(".record-helpful")).to be_empty
  end

  it "同じチームの別記録の追記や別チームの記録を指定しても、既存の反応を変更できない" do
    post reaction_path(first_note)
    other = create_record(author)
    foreign_team = Team.create!(name: "別の備品チーム")
    foreign_record = create_record(join(foreign_team))
    foreign_entry = publish(foreign_record, "outcome", "別チームの結果")
    expect_hidden(team_record_entry_helpful_reaction_path(team, other, first_note))
    expect_hidden(team_record_entry_helpful_reaction_path(team, record, foreign_entry))
    expect_hidden(team_record_entry_helpful_reaction_path(team, foreign_record, foreign_entry))
    expect_hidden(team_record_entry_helpful_reaction_path(foreign_team, foreign_record, foreign_entry))
  end

  it "案内の未確認、退会済み、未ログインの時は既存の反応を追加・取り消しできない" do
    post reaction_path(outcome)
    reader.update!(welcome_seen_at: nil)
    expect_redirect_for_writes(team_welcome_path(team))
    reader.update!(left_at: Time.current)
    expect_hidden(reaction_path(outcome))
    delete session_path
    expect_redirect_for_writes(new_session_path)
  end

  def join(group)
    user = create(:user, email_verified_at: Time.current)
    group.memberships.create!(user: user, role: "member", joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end

  def create_record(member)
    member.team.records.create!(opened_by_membership: member, title: "備品の交換窓口",
                                origin: "consultation", status: "completed")
  end

  def publish(target, kind, body)
    RecordEntry.publish!(record: target, membership: target.opened_by_membership, kind: kind, body: body)
  end

  def sign_in(member)
    post session_path, params: { email: member.user.email, password: member.user.password }
    expect(response).to redirect_to(account_path)
  end

  def reaction_path(entry, options = {})
    team_record_entry_helpful_reaction_path(team, record, entry, options)
  end

  def html
    Nokogiri::HTML(response.body)
  end

  def reaction_box(entry)
    html.at_css("#helpful_record_entry_#{entry.id}")
  end

  def expect_control(entry, count:, selected:, label: "助かった")
    box = reaction_box(entry)
    count_text = box.at_css(".record-helpful-count")
    expect(count_text.text.strip).to end_with("への#{label} #{count}件")
    button = box.at_css("button")
    action = selected ? "#{label}を取り消す" : label
    expect([ button["aria-label"], button["aria-describedby"] ]).to eq([ action, count_text["id"] ])
  end

  def expect_total(target, count)
    total = html.at_css("#record_#{target.id} .record-helpful-total")
    included = target.direct_share? ? "コメント" : "追記"
    reaction = target.direct_share? ? "いいね" : "助かった"
    expect(total.text.strip).to eq("「#{reaction}」合計 #{count}件（#{included}分を含む）")
    expect(total["aria-live"]).to eq("polite")
  end

  def sign_in_to_trial
    %w[設備・備品 お客様対応].each { |name| Category.find_or_create_by!(team_id: nil, name: name) }
    account = create(:user, email_verified_at: Time.current)
    trial = PersonalTrial.start!(account)
    delete session_path
    post session_path, params: { email: account.email, password: account.password }
    expect(response).to redirect_to(account_path)
    trial
  end

  def expect_share_reactions(entry, count:, total:)
    expect(reaction_box(entry).at_css(".record-helpful-count").text.strip).to eq("この投稿へのいいね #{count}件")
    aggregate = html.at_css("#helpful_total_record_#{entry.record_id}")
    expect(aggregate.text.strip).to eq("「いいね」合計 #{total}件（コメント分を含む）")
  end

  def expect_hidden(path)
    %i[post delete].each do |method|
      expect { public_send(method, path) }.not_to change(HelpfulReaction, :count)
      expect(response).to have_http_status(:not_found)
    end
  end

  def expect_redirect_for_writes(location)
    %i[post delete].each do |method|
      expect { public_send(method, reaction_path(outcome)) }.not_to change(HelpfulReaction, :count)
      expect(response).to redirect_to(location)
    end
  end
end
