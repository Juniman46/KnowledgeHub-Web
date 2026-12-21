require "rails_helper"

RSpec.describe "記録操作時のログ保護", type: :request do
  let(:user) { create(:user, email_verified_at: Time.current) }
  let(:category) { Category.find_or_create_by!(name: "設備・備品") }
  let(:log_output) { StringIO.new }
  let(:synthetic_input) { "SyntheticRecordInput#{SecureRandom.hex(10)}" }

  around { |example| capture_request_logs(log_output) { example.run } }

  before do
    membership
    post session_path, params: { email: user.email, password: user.password }
    expect(response).to have_http_status(:see_other)
    log_output.truncate(0)
    log_output.rewind
  end

  shared_examples "相談ログの保護" do
    it "相談の確認・入力エラー・保存・リダイレクトで表題と本文をマスクする" do
      fields = record_input
      post confirm_team_records_path(team), params: { consultation: fields.merge(category_id: -1) }
      expect(response).to have_http_status(:unprocessable_content)
      expect(logged?("Completed 422")).to be(true)

      post confirm_team_records_path(team), params: { consultation: fields }
      expect(response).to have_http_status(:ok)
      expect(response.body.include?(fields[:body])).to be(true)
      expect(logged?("Completed 200")).to be(true)

      token = confirmation_token
      post consult_team_records_path(team), params: { confirmation: token }
      record = team.records.find_by!(title: fields[:title])
      expect(record.original_entry.latest_version.body == fields[:body]).to be(true)
      follow_record_redirect(record)
      expect(logged?("Record Create")).to be(true)
      expect(logged?(token)).to be(false), "確認トークンがログに記録されています"
      expect_safe_logs!(%("category_id"=>"#{category.id}"))
    end
  end

  shared_examples "直接共有ログの保護" do
    it "直接共有の確認・保存と、その記録へのコメントの入力をマスクする" do
      fields = record_input
      post confirm_share_team_records_path(team), params: { direct_share: fields }
      expect(response).to have_http_status(:ok)
      expect(response.body.include?(fields[:body])).to be(true)

      post publish_share_team_records_path(team), params: { confirmation: confirmation_token }
      record = team.records.find_by!(title: fields[:title])
      expect(record.outcome_entry.latest_version.body == fields[:body]).to be(true)
      follow_record_redirect(record)
      submit_addendum(record, "コメント")
    end
  end

  shared_examples "返信ログの保護" do
    it "返信と返信の訂正を保存し、リクエストとSQLのログをマスクする" do
      record = reply_target
      body = "#{synthetic_input}返信"
      post team_record_replies_path(team, record),
           params: { reply: { body: body, submission_key: SecureRandom.uuid } }
      follow_record_redirect(record)

      reply = record.replies.find_by!(author_membership: membership)
      expect(reply.latest_version.body == body).to be(true)
      patch team_record_entry_correction_path(team, record, reply),
            params: { correction: { body: "#{synthetic_input}訂正", base_version: reply.latest_version.version_no } }
      expect(reply.reload.latest_version.body == "#{synthetic_input}訂正").to be(true)
      follow_record_redirect(record)
      expect_safe_logs!(%("base_version"=>"1"))
    end
  end

  shared_examples "対応ログの保護" do
    it "対応メモ・完結結果・追記の保存とリダイレクトをマスクする" do
      record = create_consultation
      memo = "#{synthetic_input}対応メモ"
      revision = Draft.progress_for(record, membership).progress_revision
      patch team_record_progress_note_path(team, record),
            params: { operation: "draft", progress_note: { body: memo, revision: revision } }
      expect(response).to have_http_status(:see_other)
      expect(Draft.progress_for(record, membership).body == memo).to be(true)
      follow_redirect!
      expect(response).to have_http_status(:ok)

      result = "#{synthetic_input}完結結果"
      post team_record_outcome_path(team, record), params: { outcome: { body: result } }
      expect(record.reload.outcome_entry.latest_version.body == result).to be(true)
      follow_record_redirect(record)
      submit_addendum(record, "追記")
    end
  end

  shared_examples "チームの記録ログ" do
    include_examples "相談ログの保護"
    include_examples "直接共有ログの保護"
    include_examples "返信ログの保護"
    include_examples "対応ログの保護"
  end

  context "通常チーム" do
    let(:team) { Team.create!(name: "通常チーム") }
    let(:membership) { add_member(user) }
    let(:reply_target) { create_consultation(add_member(create(:user))) }

    include_examples "チームの記録ログ"

    it "掲載案・補足・結果の入力を外部AIへ送らずマスクする" do
      expect(TextPolisher).not_to receive(:review)
      fields = record_input
      post confirm_share_team_records_path(team), params: { direct_share: fields, proposal_body: synthetic_input }
      expect(response).to have_http_status(:ok)

      post resolve_share_team_records_path(team),
           params: { direct_share: fields, answers: { test: synthetic_input }, supplements: { test: synthetic_input } }
      expect(response).to have_http_status(:unprocessable_content)

      record = create_consultation
      outcome = {
        body: synthetic_input, result_input: synthetic_input,
        proposed_result: synthetic_input, proposed_texts: [ synthetic_input ]
      }
      post team_record_outcome_path(team, record), params: { outcome: outcome }
      follow_record_redirect(record)
      expect_safe_logs!("result_input")
    end
  end

  context "体験チーム" do
    let(:team) do
      category
      Category.find_or_create_by!(name: "お客様対応")
      PersonalTrial.start!(user)
    end
    let(:membership) { team.memberships.find_by!(user: user) }
    let(:reply_target) { team.trial_sample("machine") }

    include_examples "チームの記録ログ"
  end

  def add_member(account)
    team.memberships.create!(user: account, role: "member", joined_at: Time.current, welcome_seen_at: Time.current)
  end

  def create_consultation(author = membership)
    ConsultationForm.new(category_id: category.id, title: "テストの相談", body: "合成の原文",
                         submission_key: SecureRandom.uuid).save!(author)
  end

  def record_input
    { category_id: category.id, title: "#{synthetic_input}表題", body: "#{synthetic_input}本文" }
  end

  def confirmation_token
    Nokogiri::HTML(response.body).at_css("input[name='confirmation']")["value"]
  end

  def follow_record_redirect(record, **options)
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(team_record_path(team, record, options))
    follow_redirect!
    expect(response).to have_http_status(:ok)
  end

  def submit_addendum(record, kind)
    body = "#{synthetic_input}#{kind}"
    key = SecureRandom.uuid
    post team_record_addenda_path(team, record),
         params: { addendum: { body: body, submission_key: key } }
    entry = record.addenda.find_by!(submission_key: key)
    expect(entry.latest_version.body == body).to be(true)
    options = record.direct_share? ? { anchor: "comment_record_entry_#{entry.id}" } : {}
    follow_record_redirect(record, **options)
    expect_safe_logs!("record_id")
  end

  def logged?(text)
    log_output.string.include?(text)
  end

  def expect_safe_logs!(diagnostic_key)
    diagnostics = [ "Started ", "Parameters:", "Redirected to", diagnostic_key ]
    expect(diagnostics.reject { |text| logged?(text) }).to be_empty
    expect(logged?(synthetic_input)).to be(false), "合成の入力値がリクエストログまたはSQLログに記録されています"
  end
end
