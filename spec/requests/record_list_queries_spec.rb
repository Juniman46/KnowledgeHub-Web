require "rails_helper"

RSpec.describe "記録一覧・検索のSQL件数", type: :request do
  let(:team) { Team.create!(name: "問い合わせ数の検証チーム") }
  let(:category) { Category.find_or_create_by!(name: "設備・備品") }
  let(:owner) { join_team("記録者") }
  let(:reader) { join_team("追記者") }
  let(:keyword) { "交換窓口" }

  before do
    post session_path, params: { email: reader.user.email, password: reader.user.password }
    expect(response).to redirect_to(account_path)
  end

  after { team.records.each { |record| record.photo&.image&.purge } }

  { "すべての一覧" => false, "カテゴリ内の本文検索" => true }.each do |screen, search|
    it "#{screen}で表示する記録が2件から10件に増えてもSELECTは増えない" do
      params = search ? { category_id: category.id, q: keyword } : {}
      (1..2).each { |number| create_example_record(number) }
      get team_records_path(team), params: params # Warm templates and schema outside the measurements.
      small = measured_queries(params, 2)

      (3..10).each { |number| create_example_record(number) }
      large = measured_queries(params, 10)

      RSpec.configuration.reporter.message("#{screen}: 2 records = #{small.size} SELECTs, 10 records = #{large.size}")
      expect(large).not_to be_empty
      expect(large.size).to be <= small.size, "2 records: #{small.tally}; 10 records: #{large.tally}"
    end
  end

  def join_team(name)
    user = create(:user, email_verified_at: Time.current, display_name: name)
    team.memberships.create!(user: user, role: "member", joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end

  def create_example_record(number)
    status = number.even? ? "completed" : "open"
    record = team.records.create!(title: "備品の記録 #{number}", origin: "consultation", status: status,
                                  opened_by_membership: owner)
    record.record_categories.create!(category: category, is_primary: true)
    publish(record, owner, "original", "#{keyword}を調べています。")
    attach_photo(record)
    add_result_and_addenda(record) if record.completed?
  end

  def add_result_and_addenda(record)
    reply = publish(record, reader, "reply", "場所は受付です。").latest_version
    outcome = publish(record, owner, "outcome", "【結果】\n#{keyword}に問い合わせました。\n\n【補足】\n追記者さんによると、#{reply.body}")
    outcome.update!(summary_evidence: { "parts" => [ [ 0 ] ] })
    OutcomeSource.capture!(outcome, [ reply.id ], adopted_texts: [ reply.body ])
    2.times { |index| publish(record, reader, "addendum", "別の利用例 #{index + 1}") }
  end

  def attach_photo(record)
    file = Rails.root.join("spec/fixtures/files/portrait_equipment.png")
    Photo.store!(record, Rack::Test::UploadedFile.new(file, "image/png"))
  end

  def publish(record, member, kind, body)
    RecordEntry.publish!(record: record, membership: member, kind: kind, body: body)
  end

  def measured_queries(params, size)
    queries = []
    capture = lambda do |event|
      payload = event.payload
      queries << payload[:name] if payload[:name] != "SCHEMA" && payload[:sql].lstrip.start_with?("SELECT")
    end
    ActiveSupport::Notifications.subscribed(capture, "sql.active_record") do
      get team_records_path(team), params: params
    end
    expect_card_contents(size)
    queries
  end

  def expect_card_contents(size)
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect_card_counts(page, size)
    expect_entry_text(page)
  end

  def expect_card_counts(page, size)
    counts = %w[.record-card .record-summary .record-photo-thumbnail .record-addendum].map { |css| page.css(css).size }
    expect(counts).to all(eq(size))
    expect(page.css(".record-supplements").size).to eq(size / 2)
  end

  def expect_entry_text(page)
    { ".record-summary" => keyword, ".record-entry-meta" => "記録者", ".record-addendum" => "追記者" }.each do |css, text|
      entries = page.css(css).map(&:text)
      expect(entries).not_to be_empty
      expect(entries).to all(include(text))
    end
  end
end
