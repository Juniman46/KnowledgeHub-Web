require "rails_helper"
require_relative "../../db/seeds/studio_samples"

RSpec.describe "スタジオのサンプル記録", type: :request do
  let(:team) { Team.create!(name: "検証用") }
  let(:other) { Team.create!(name: "別店舗") }
  let(:reader) { create(:user, display_name: "Candy", email_verified_at: Time.current) }
  let(:member) do
    team.memberships.create!(user: reader, role: "member", joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end
  let!(:equipment) { Category.find_or_create_by!(team_id: nil, name: "設備・備品") }

  before { Category.find_or_create_by!(team_id: nil, name: "お客様対応") }

  it "指定したチームだけに8件を追加し、既存の相談を変えずに何度でも実行できる" do
    clock = ConsultationForm.new(title: "時計が止まってる", body: "確認中", category_id: equipment.id,
                                 submission_key: SecureRandom.uuid).save!(member)
    expect(TextPolisher).not_to receive(:adapter)
    expect { install }.to change(Record, :count).by(8).and change(Membership, :count).by(6)
    expect { install }.not_to(change { counts })
    expect(clock.reload.title).to eq("時計が止まってる")
    expect(clock).not_to be_studio_sample
    expect(team.records.count(&:studio_sample?)).to eq(8)
    expect(other.records).to be_empty
  end

  it "共通カテゴリを再利用し、新しい2カテゴリを他店に出さない" do
    install
    expect(Category.where(team: team).pluck(:name)).to match_array(%w[スタジオ運営 レッスン])
    expect(Category.visible_to(other.id).pluck(:name) & %w[スタジオ運営 レッスン]).to be_empty
    expect(equipment.records.count).to eq(3)
  end

  it "同名の利用者に発言や反応を付けず、架空の名義にはメール認証・再設定用のリンクを発行しない" do
    member
    expect { install }.to change(User, :count).by(6)
    expect(RecordEntry.where(author_membership: member)).to be_empty
    expect(HelpfulReaction.where(membership: member)).to be_empty
    User.where(id: team.memberships.select(:user_id)).where.not(id: reader.id).find_each do |user|
      expect(user.email).to end_with("@studio-sample.invalid")
      expect(user.email_verified_at).to be_nil
      expect(user.confirmation_delivery).to be_nil
      expect(User.password_reset_delivery(user.email)).to be_nil
    end
  end

  it "共有・相談中・完結済みを区別し、本文とコメントの反応数を一覧に表示する" do
    list_records
    expect(page.css(".record-status").map { |e| e.text.strip }.tally).to eq("共有" => 3, "相談中" => 3, "完結済み" => 2)
    expect(page.css(".record-card-meta").map(&:text)).to all(include("サンプル"))
    totals = page.css(".record-helpful-total").map { |total| total.text.strip }
    expected = [ "「いいね」合計 6件（コメント分を含む）", "「いいね」合計 4件（コメント分を含む）", "「助かった」合計 6件（追記分を含む）",
                 "「助かった」合計 3件（追記分を含む）", "「いいね」合計 6件（コメント分を含む）" ]
    expect(totals).to eq(expected)
    expect(page.text).to include("誰や〜！笑", "青いテープ", "番号札")
    expect(page.text).not_to include("フットワーク")
  end

  it "エレファントの検索で相談と練習会が両方見つかる" do
    list_records("エレファント")
    expect(page.css(".record-card h2").map { |h| h.text.strip }).to eq(
      [ "水曜のお昼、誰か練習付き合って〜", "エレファント、腰が丸まるんやけど…" ]
    )
    expect(page.text).to include("さっきのエレファント", "ニュートラル")
  end

  it "リングの利用条件は結果に残し、詳細ではサンプル要約と明示する" do
    list_records("青いテープ")
    expect(page.at_css(".record-summary").text).to include("【結果】", "Candy", "隣のクラス専用")
    expect(page.at_css(".record-supplements").text).to include("ミナ・ナオ")
    ring = team.records.find_by!(title: "棚のリング、8個のうち7個使える？")
    get team_record_path(team, ring)
    expect(page.at_css(".completion-ai-label").text).to include("サンプル要約")
  end

  it "一部の記録しか残っていないときに重複を作ったり取り下げを戻したりしない" do
    install
    team.records.find_by!(title: "エレファント、腰が丸まるんやけど…").update!(status: "withdrawn")
    previous = counts
    expect { install }.to raise_error(RuntimeError, /一部/)
    expect(counts).to eq(previous)
    expect(team.records.count).to eq(7)
  end

  it "IDとチーム名が一致しないときは何も追加しない" do
    previous = counts
    expect { install(other.name) }.to raise_error(ActiveRecord::RecordNotFound)
    expect(counts).to eq(previous)
  end

  it "途中で保存に失敗した場合はカテゴリと名義を含めて元に戻す" do
    previous = counts
    allow(RecordEntry).to receive(:publish!).and_raise(ActiveRecord::RecordInvalid)
    expect { install }.to raise_error(ActiveRecord::RecordInvalid)
    expect(counts).to eq(previous)
  end

  def install(name = team.name)
    StudioSamples.install!(team_id: team.id, expected_name: name)
  end

  def counts
    [ Category, User, Membership, Record, RecordEntry, HelpfulReaction ].map(&:count)
  end

  def list_records(query = nil)
    member
    install
    post session_path, params: { email: reader.email, password: reader.password }
    get team_records_path(team), params: { q: query }
    expect(response).to have_http_status(:ok)
  end

  def page
    Nokogiri::HTML(response.body)
  end
end
