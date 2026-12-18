require "rails_helper"
require "net/http"

RSpec.describe "利用枠の確定後に相談完結の権限を確認する", type: :request do
  self.use_transactional_tests = false
  include ActiveSupport::Testing::TimeHelpers

  let(:quota_date) { Date.new(2026, 12, 17) }
  let!(:team) { Team.create!(name: "利用枠と完結権限の確認チーム") }
  let!(:category) { Category.create!(name: "利用枠と完結権限の確認カテゴリ") }
  let(:actor) { join("送信操作者", role: actor_role) }
  let(:actor_role) { "member" }
  let(:owner) { actor }
  let(:colleague) { join("仲間") }
  let(:consultation_body) { "相談の共有済み本文です。" }
  let(:selected_body) { "予備の端末に切り替えました。" }
  let(:manual_body) { "手入力途中の対応結果です。" }
  let(:summary) { "予備端末に切り替えました。" }
  let(:source_kind) { "progress" }
  let(:record) do
    ConsultationForm.new(title: "利用枠を検証する相談", body: consultation_body, category_id: category.id,
                         submission_key: SecureRandom.uuid).save!(owner)
  end
  let(:source) { publish(record, actor, source_kind, selected_body).latest_version }
  let(:http) { instance_spy(Net::HTTP) }
  let(:settings) do
    {
      "TEXT_POLISHER_OPENAI_ENABLED" => "1",
      "TEXT_POLISHER_ALLOWED_TEAM_IDS" => team.id.to_s,
      "OPENAI_API_KEY" => "fictional-key-for-completion-quota-specs",
      "TEXT_POLISHER_DAILY_APP_LIMIT" => nil,
      "TEXT_POLISHER_DAILY_USER_LIMIT" => nil,
      "TEXT_POLISHER_MAX_INPUT_CHARACTERS" => nil
    }
  end

  around { |example| travel_to(Time.utc(2026, 12, 17, 0)) { example.run } }

  before do
    allow(Rails.env).to receive_messages(production?: true, test?: false)
    allow(ENV).to receive(:[]).and_wrap_original do |read, key|
      settings.fetch(key) { read.call(key) }
    end
    allow(ENV).to receive(:fetch).and_wrap_original do |read, key, *args|
      settings.fetch(key) { read.call(key, *args) }
    end
    allow(Net::HTTP).to receive(:new).with("api.openai.com", 443, nil).and_return(http)
    allow(http).to receive(:request).and_return(fixed_response)
    post session_path, params: { email: actor.user.email, password: actor.user.password }
    expect(response).to redirect_to(account_path)
  end

  after do
    quotas.delete_all
    remove_team_records
    memberships = Membership.where(team: team)
    users = User.where(id: memberships.pluck(:user_id))
    memberships.delete_all
    users.destroy_all
    team.destroy!
    category.destroy!
  end

  it "利用枠の確保中に相談が完結した場合は送信も旧フォームの再表示もしない" do
    fields = preview_fields
    while_committing_quota(method(:complete)) { post_outcome(fields) }

    expect(record.reload).to be_completed
    expect_protected_response
  end

  it "利用枠の確保中に相談が取り下げられた場合は送信も旧フォームの再表示もしない" do
    fields = preview_fields
    while_committing_quota(method(:withdraw)) { post_outcome(fields) }

    expect(record.reload.status).to eq("withdrawn")
    expect_protected_response
  end

  it "利用枠の確保中に所属が解除された場合は送信も旧フォームの再表示もしない" do
    fields = preview_fields
    while_committing_quota(method(:leave_team)) { post_outcome(fields) }

    expect(actor.reload.left_at).to be_present
    expect_protected_response
  end

  context "完結を代理する場合" do
    let(:owner) { join("退会した相談者") }
    let(:source_kind) { "reply" }

    before do
      source
      owner.update!(left_at: Time.current)
    end

    it "仲間の返信が増え、最後の返信者でなくなった場合は送信も旧フォームの再表示もしない" do
      fields = preview_fields
      add_reply = -> { publish(record, colleague, "reply", "最後に追加された返信です。") }
      while_committing_quota(add_reply) { post_outcome(fields) }

      expect(record.replies.last.author_membership).to eq(colleague)
      expect_protected_response
    end

    context "操作時は代表者の場合" do
      let(:actor_role) { "representative" }

      it "別のメンバーに代表を交代し、最後の返信者でもない場合は送信も旧フォームの再表示もしない" do
        publish(record, colleague, "reply", "代表者ではない仲間の返信です。")
        fields = preview_fields
        while_committing_quota(method(:transfer_representative)) { post_outcome(fields) }

        expect(actor.reload).to have_attributes(role: "member", left_at: nil)
        expect_protected_response
      end

      it "代表を交代しても最後の返信者であれば確定した枠で送信できる" do
        fields = preview_fields
        expect_committed_quota_during_http
        while_committing_quota(method(:transfer_representative)) { post_outcome(fields) }

        expect(actor.reload).to have_attributes(role: "member", left_at: nil)
        expect(response).to have_http_status(:ok)
        expect(page.at_css("textarea[name='outcome[proposed_texts][]']").text).to include(selected_body)
        expect(http).to have_received(:request).once
        expect_reserved
      end
    end
  end

  it "枠の確定後にDBエラーで権限が確認できない場合は本文やDB詳細を表示せず送信しない" do
    fields = preview_fields
    fail_record_reads_after_commit { post_outcome(fields) }

    expect_protected_response
    expect(response.body).not_to include("fictional post-commit authorization read failure")
  end

  it "本人の権限が維持されていれば確定した枠で送信できる" do
    fields = preview_fields
    expect_committed_quota_during_http
    post_outcome(fields)

    expect(response).to have_http_status(:ok)
    expect(page.at_css("textarea[name='outcome[proposed_texts][]']").text).to include(selected_body)
    expect(http).to have_received(:request).once
    expect_reserved
  end

  it "権限を保った通常の通信失敗では原文、選択、直前の署名済みAI要約を保持する" do
    fields = preview_fields
    allow(http).to receive(:request).and_raise(Net::ReadTimeout)
    post_outcome(fields)

    expect(response).to have_http_status(:unprocessable_content)
    expect(page.text).to include(selected_body, manual_body)
    expect(page.at_css("textarea[name='outcome[proposed_texts][]'][readonly]").text.strip).to eq(summary)
    checked_sources = page.css("input[name='outcome[source_version_ids][]'][checked]")
    expect(checked_sources.map { |input| input["value"] }).to eq([ source.id.to_s ])
    expect(page.at_css("button[name='outcome[adopt]']")).to be_present
    expect(http).to have_received(:request).once
    expect_reserved
  end

  context "直接共有の場合" do
    it "相談が存在しなくても所属が有効なら確定した枠で送信できる" do
      expect_committed_quota_during_http(direct: true)
      post_direct_share

      expect(response).to have_http_status(:ok)
      expect(page.at_css("textarea[name='proposal_body']").text).to include(selected_body)
      expect(http).to have_received(:request).once
      expect_reserved
    end

    it "利用枠の確保中に別接続で所属が解除された場合は確定した枠を保持して送信を止める" do
      while_committing_quota(method(:leave_team), consultation: nil) { post_direct_share }

      expect(actor.reload.left_at).to be_present
      expect(response).to have_http_status(:unprocessable_content)
      expect(page.text).to include(TextPolisher::Unavailable::MESSAGE)
      expect(page.at_css("textarea[name='direct_share[body]']").text).to include(selected_body)
      expect(http).not_to have_received(:request)
      expect_reserved
    end
  end

  def while_committing_quota(change, consultation: record)
    with_sender do |sender|
      sender_pid = sender.select_value("SELECT pg_backend_pid()")
      expect(sender).to receive(:commit_db_transaction).once.and_wrap_original do |commit|
        cache_completion_access(consultation) if consultation
        expect(other_connection { |observer| update_from(observer, change) }).not_to eq(sender_pid)
        commit.call
      end
      yield
    end
  end

  def cache_completion_access(consultation)
    membership = Membership.active.find_by(id: actor.id, team_id: actor.team_id, user_id: actor.user_id)
    current = Record.find_by(id: consultation.id, team_id: consultation.team_id)
    expect(current.open_consultation_by?(membership)).to be(true)
  end

  def update_from(observer, update)
    observer_pid = observer.select_value("SELECT pg_backend_pid()")
    update.call
    observer_pid
  end

  def fail_record_reads_after_commit
    with_sender do |sender|
      committed = false
      expect(sender).to receive(:commit_db_transaction).once.and_wrap_original do |commit|
        commit.call
        committed = true
      end
      stub_record_reads(sender) { committed }
      yield
    end
  end

  def stub_record_reads(sender)
    allow(sender).to receive(:select_all).and_wrap_original do |query, arel, name = nil, *args, **options|
      if yield && name == "Record Load"
        raise ActiveRecord::ConnectionFailed, "fictional post-commit authorization read failure"
      end

      query.call(arel, name, *args, **options)
    end
  end

  def with_sender
    Record.connection_pool.with_connection do |sender|
      RSpec::Mocks.with_temporary_scope { yield sender }
    end
  end

  def other_connection(&)
    observer = Thread.new { Record.connection_pool.with_connection(&) }
    Timeout.timeout(5) { observer.value }
  ensure
    observer&.kill&.join
  end

  def expect_committed_quota_during_http(direct: false)
    allow(http).to receive(:request) do |request|
      Record.connection_pool.with_connection { |sender| expect(sender).not_to be_transaction_open }
      expect(committed_quota_counts).to eq(reserved_counts)
      expect_input(request, direct)
      fixed_response
    end
  end

  def expect_input(request, direct)
    input = JSON.parse(JSON.parse(request.body).fetch("input"))
    expect(input).to eq(expected_input(direct).as_json)
  end

  def expected_input(direct)
    entry = { source_index: 0, parts: [ { part_index: 0, text: selected_body } ] }
    return [ entry ] if direct

    { consultation: consultation_body, sources: [ entry.merge(kind: source_kind) ] }
  end

  def committed_quota_counts
    other_connection { |observer| observer.transaction { quota_counts(quotas.lock("FOR UPDATE NOWAIT")) } }
  end

  def expect_protected_response
    aggregate_failures do
      expect(response).to have_http_status(:not_found)
      expect_no_completion_form
      expect(http).not_to have_received(:request)
      expect_reserved
    end
  end

  def expect_no_completion_form
    expect(response.body).not_to include(consultation_body, selected_body, manual_body, summary)
    expect(page.at_css("form textarea, button[name^='outcome[']")).to be_nil
  end

  def join(name, role: "member")
    user = create(:user, display_name: name, email_verified_at: Time.current)
    team.memberships.create!(user: user, role: role, joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end

  def publish(consultation, membership, kind, body)
    RecordEntry.publish!(record: consultation, membership: membership, kind: kind, body: body)
  end

  def complete
    result = Record.find(record.id).complete_consultation!(
      membership: Membership.find(owner.id), body: "完結した結果です。"
    )
    expect(result).to eq(:completed)
  end

  def withdraw
    current = Record.find(record.id)
    membership = Membership.find(owner.id)
    expect(current.withdraw_consultation!(membership, confirmation: current.withdrawal_confirmation(membership)))
      .to eq(:withdrawn)
  end

  def transfer_representative
    Membership.transaction do
      Membership.find(actor.id).update!(role: "member")
      Membership.find(colleague.id).update!(role: "representative")
    end
  end

  def leave_team
    Membership.find(actor.id).update!(left_at: Time.current)
  end

  def preview_fields
    proposal = OutcomeProposal.polished(record, actor, [ source ], { proposed_texts: [ summary ] }, order: [ 0 ])
    { source_version_ids: [ source.id ], body: manual_body, proposed_texts: [ summary ], preview_token: proposal.token }
  end

  def post_outcome(fields)
    post preview_team_record_outcome_path(team, record), params: { outcome: fields }
  end

  def post_direct_share
    post polish_share_team_records_path(team), params: {
      direct_share: { category_id: category.id, title: "利用枠を検証する直接共有", body: selected_body }
    }
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def quotas
    TextPolisher::DailyQuota.where(quota_date: quota_date).order(:scope, :subject_id)
  end

  def quota_counts(relation = quotas)
    relation.pluck(:scope, :subject_id, :attempts)
  end

  def reserved_counts
    [ [ "app", 0, 1 ], [ "user", actor.user_id, 1 ] ]
  end

  def expect_reserved
    expect(quota_counts).to eq(reserved_counts)
  end

  def fixed_response
    part = { part_index: 0, headings: [ "tried" ], rewrite: "", ambiguities: [], candidates: [] }
    items = [ { source_index: 0, parts: [ part ] } ]
    content = [ { type: "output_text", text: { items: items }.to_json } ]
    payload = { status: "completed", output: [ { type: "message", role: "assistant", content: content } ] }
    Net::HTTPOK.new("1.1", "200", "OK").tap { |reply| allow(reply).to receive(:body).and_return(payload.to_json) }
  end

  def remove_team_records
    records = Record.where(team: team)
    entries = RecordEntry.where(record: records)
    EntryVersion.where(entry: entries).delete_all
    entries.delete_all
    RecordCategory.where(record: records).delete_all
    records.delete_all
  end
end
