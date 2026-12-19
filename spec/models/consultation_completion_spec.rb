require "rails_helper"

RSpec.describe Record, type: :model do
  it "掲載案を採用すると、その本文と元の版を一緒に確定し、手入力が異なる再送にも同じ結果を返す" do
    team = Team.create!(name: "設備係")
    owner = team.memberships.create!(user: create(:user, display_name: "ユイ"), role: "member", joined_at: Time.current)
    record = team.records.create!(title: "設備の交換", origin: "consultation", status: "open", opened_by_membership: owner)
    memo = RecordEntry.publish!(record: record, membership: owner, kind: "progress", body: "購入店からの回答待ちです。")
    proposal = OutcomeProposal.originals(record, owner, [ memo.published_version ])

    expect(record.complete_consultation!(membership: owner, body: "手入力の下書き", proposal: proposal)).to eq(:completed)
    entry = record.reload.outcome_entry
    expect(entry.published_version.body).to eq("ユイ（対応メモ）\n購入店からの回答待ちです。")
    expect(entry.outcome_sources.sole.source_version).to eq(memo.published_version)
    replay = record.complete_consultation!(membership: owner, body: "", proposal: proposal)
    expect(replay).to eq(:already_completed)
  end

  it "通常チームの完結では teams を更新しない" do
    team = Team.create!(name: "設備係")
    member = team.memberships.create!(user: create(:user), role: "member", joined_at: Time.current)
    record = open_record(team, member)

    expect(team_updates { complete(record, member) }).to be_empty
    expect(team.reload.trial_completed_at).to be_nil
  end

  it "体験所有者の最初の完結時刻を保存し、後続の完結では teams を更新しない" do
    user = create(:user, email_verified_at: Time.current)
    team = Team.create!(name: "体験チーム", trial_owner: user)
    member = team.memberships.create!(user:, role: "member", joined_at: Time.current)
    fictional = team.memberships.create!(user: create(:user), role: "member", joined_at: Time.current)

    post = open_record(team, fictional)
    expect(team_updates { complete(post, fictional) }).to be_empty
    expect(team.reload.trial_completed_at).to be_nil
    first = open_record(team, member)
    expect(team_updates { complete(first, member) }.size).to eq(1)
    first_completion = first.reload.outcome_entry.published_at
    expect(team.reload.trial_completed_at).to eq(first_completion)

    second = open_record(team, member)
    expect(team_updates { complete(second, member) }).to be_empty
    expect(team.reload.trial_completed_at).to eq(first_completion)
  end

  it "配置変更前の確認内容や掲載案を、再確認なしで別の本文として採用させない" do
    team = Team.create!(name: "設備係")
    owner = team.memberships.create!(user: create(:user), role: "member", joined_at: Time.current)
    record = team.records.create!(title: "備品", origin: "consultation", status: "open", opened_by_membership: owner)
    entry = RecordEntry.publish!(record: record, membership: owner, kind: "original", body: "備品は使えますか。")
    memo = RecordEntry.publish!(record: record, membership: owner, kind: "progress", body: "雨天時は使用禁止。")
    ids = [ memo.latest_version.id ]
    verifier = Rails.application.message_verifier(:outcome_sources)
    purpose = "record/#{record.id}/membership/#{owner.id}"
    token = verifier.generate([ ids, "summary-v3", {} ], purpose: purpose)

    expect { OutcomeSource.read(record, owner, token) }.to raise_error(OutcomeSource::InvalidSelection)

    context = [ "consultation-summary-v3", owner.id, record.id, ids, nil, entry.latest_version.id ]
    review = TextPolisher::Review.new([]).sign(context)
    consultation = ConsultationPolishing.new(record, owner, [ memo.latest_version ], nil)
    expect { TextPolisher::Review.restore(review, consultation.context) }.to raise_error(TextPolisher::Review::Expired)
  end

  def team_updates(&)
    queries = []
    capture = ->(event) { queries << event.payload[:sql] if event.payload[:sql].start_with?('UPDATE "teams"') }
    ActiveSupport::Notifications.subscribed(capture, "sql.active_record", &)
    queries
  end

  def open_record(team, member)
    team.records.create!(title: "確認用の相談", origin: "consultation", status: "open", opened_by_membership: member)
  end

  def complete(record, member)
    expect(record.complete_consultation!(membership: member, body: "確認用の結果")).to eq(:completed)
  end
end
