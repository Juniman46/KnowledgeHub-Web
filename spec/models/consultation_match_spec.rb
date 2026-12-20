require "rails_helper"

RSpec.describe ConsultationMatch, type: :model do
  let(:team) { Team.create!(name: "スタジオ") }
  let(:member) { join(team, "ミナ") }
  let(:question) { "３番のスプリングからカタン。前の業者さんに連絡すればいいですか？" }

  def join(group, name)
    group.memberships.create!(user: create(:user, display_name: name), role: "member", joined_at: Time.current)
  end

  def consult(title, actor: member, status: "open", origin: "consultation")
    actor.team.records.create!(title:, opened_by_membership: actor, origin:, status:)
  end

  def publish(record, kind, body, author: member)
    RecordEntry.publish!(record:, membership: author, kind:, body:)
  end

  def matches(title: "", body: question)
    described_class.find(team:, title:, body:)
  end

  it "全角の機器番号や擬音を照合し、同じ機器の相談を優先して完結と相談中から各1件を返す" do
    completed = consult("3番のリフォーマーから異音", status: "completed")
    publish(completed, "original", "押しても戻しても音がします。")
    publish(completed, "outcome", "業者さんにスプリングを交換してもらいました。")
    consult("スプリングの異音", status: "completed")
    current = consult("バネから異音")
    consult("3番のリフォーマーの掃除はいつ？")
    consult("13番のスプリングからカタン、業者さんは？")

    expect(matches).to eq([ completed, current ])
  end

  it "番号を省いた擬音と関連機器も照合し、異なる機器や無関係な症状だけでは表示しない" do
    past = consult("3番のリフォーマーから異音", status: "completed")
    consult("扇風機から異音")
    consult("スプリングの掃除について")

    expect(matches(body: "スプリングからカタン")).to eq([ past ])
    expect(matches(body: "リフォーマーからギシギシ音がする")).to eq([ past ])
  end

  it "公開されている訂正を使い、古い原文は表示検索のどちらにも使わない" do
    record = consult("スタジオ設備")
    entry = publish(record, "original", "ロッカーの鍵がありません。")
    entry.correct_body!(member:, body: question, base_version: 1)

    expect(matches).to eq([ record ])
    expect(matches(body: "ロッカー")).to be_empty
    expect(described_class.summary(record, question:)[:symptom]).to eq(question)
  end

  it "新しい100件より古い相談も拾う" do
    old = consult("3号機の異音", status: "completed")
    100.times { consult("シフト変更について") }

    expect(matches).to eq([ old ])
  end

  it "他チーム、取り下げ、下書き、共有は除く" do
    consult(question, actor: join(Team.create!(name: "別のスタジオ"), "ナオ"))
    consult(question, status: "withdrawn")
    consult(question, status: "draft")
    consult(question, origin: "direct_share", status: "completed")
    expect(matches).to be_empty
  end

  it "非表示の版、対応メモ、相談中の未確定結果、追記は含めない" do
    record = consult("お知らせ")
    entry = publish(record, "original", "レッスン後にお知らせがあります。")
    entry.entry_versions.create!(version_no: 2, body: question, editor_membership: member)
    publish(record, "progress", question)
    publish(record, "outcome", question)
    publish(consult("過去の相談", status: "completed"), "addendum", question)

    expect(matches).to be_empty
    expect(described_class.summary(record, question:)).to eq(
      symptom: "レッスン後にお知らせがあります。", result: nil, reference: nil
    )
  end

  it "現行の返信や完結した結果にだけ記載があっても候補になり、訂正された古い内容は除く" do
    current = consult("備品の確認")
    reply = publish(current, "reply", "3番のスプリングから異音がしています。")
    completed = consult("別の備品の確認", status: "completed")
    publish(completed, "outcome", "3番のスプリングの異音を確認しました。")
    expect(matches).to contain_exactly(current, completed)

    reply.correct_body!(member:, body: "備品の収納は受付です。", base_version: 1)
    expect(matches).to eq([ completed ])
  end

  it "本文、結果、質問に関係のある返信を本人の言葉のまま抜粋する" do
    record = consult("3番のリフォーマーから異音", status: "completed")
    publish(record, "original", "押しても戻してもカタン。")
    publish(record, "reply", "次回はお休みです。")
    publish(record, "reply", "受付に点検票あったよ！私から業者さんに連絡しとくね。", author: join(team, "ユイ"))
    publish(record, "outcome", "スプリングを交換したら異音が止まりました。")

    expect(described_class.summary(record, question:)).to eq(
      symptom: "押しても戻してもカタン。", result: "スプリングを交換したら異音が止まりました。",
      reference: "ユイ：受付に点検票あったよ！私から業者さんに連絡しとくね。"
    )
    expect(described_class.summary(record, question: "靴箱はどこ？")[:reference]).to be_nil
  end

  it "機器番号や定型句だけでは照合せず、表題や本文の固有語も使う" do
    entry = consult("３番のロッカーに忘れ物")
    expect(matches(body: "3番について相談です")).to be_empty
    expect(matches(title: "ﾛｯｶｰ", body: "")).to eq([ entry ])
    expect(matches(body: "")).to be_empty
  end

  it "編集中の文字列を SQL やバインド値に渡さない" do
    consult("3番のリフォーマーから異音")
    statements = []
    capture = ->(event) { statements << event.payload.values_at(:sql, :binds).inspect }
    ActiveSupport::Notifications.subscribed(capture, "sql.active_record") do
      matches(title: "非公開の仮表題", body: "この相談文は編集中です。#{question}")
    end
    expect(statements.join).not_to include("非公開", "編集中", "カタン", "業者")
  end
end
