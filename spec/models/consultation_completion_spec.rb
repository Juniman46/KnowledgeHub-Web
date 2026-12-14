require "rails_helper"

RSpec.describe Record, type: :model do
  it "掲載案を採用すると、その本文と元の版を一緒に確定し、手入力が異なる再送にも同じ結果を返す" do
    team = Team.create!(name: "設備係")
    owner = team.memberships.create!(user: create(:user, display_name: "ユイ"), role: "member", joined_at: Time.current)
    record = team.records.create!(title: "設備の交換", origin: "consultation", status: "open", opened_by_membership: owner)
    memo = RecordEntry.publish!(record: record, membership: owner, kind: "progress", body: "購入店からの回答待ちです。")
    proposal = OutcomeProposal.prepare(record, owner, [ memo.published_version.id ], originals: true)

    expect(record.complete_consultation!(membership: owner, body: "手入力の下書き", proposal: proposal)).to eq(:completed)
    entry = record.reload.outcome_entry
    expect(entry.published_version.body).to eq("ユイ（対応メモ）\n購入店からの回答待ちです。")
    expect(entry.outcome_sources.sole.source_version).to eq(memo.published_version)
    replay = record.complete_consultation!(membership: owner, body: "", proposal: proposal)
    expect(replay).to eq(:already_completed)
  end
end
