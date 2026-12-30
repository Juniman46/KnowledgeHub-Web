require "rails_helper"

RSpec.describe "本人専用の体験チーム", type: :request do
  let(:owner) { create(:user, email_verified_at: Time.current) }
  let(:other) { create(:user, email_verified_at: Time.current) }

  before do
    %w[設備・備品 お客様対応].each { |name| Category.find_or_create_by!(team_id: nil, name: name) }
  end

  it "未ログイン、未認証、別ユーザーでの古いフォームからは作成できない" do
    expect { start_trial }.not_to change(Team, :count)
    expect(response).to redirect_to(new_session_path)
    pending = create(:user)
    sign_in(pending)
    expect { start_trial(pending) }.not_to change(Team, :count)
    sign_in(other)
    expect { start_trial }.not_to change(Team, :count)
    expect(response).to have_http_status(:not_found)
  end

  it "選択画面を表示するだけでは作成せず、本人のPOSTで9件を投入して繰り返しの操作で再利用する" do
    sign_in(owner)
    expect { get account_path }.not_to(change { counts })
    expect(response.body).to include("まずは体験してみる")
    expect(TextPolisher).not_to receive(:adapter)
    expect(PersonalInvitationNotifier).not_to receive(:deliver)

    other_id = other.id
    expect { start_trial(owner, team_id: other_id, trial_owner_id: other_id, name: "上書き") }
      .to change(Team, :count).by(1).and change(Record, :count).by(9).and change(User, :count).by(6)
    trial = owner.reload.trial_team
    expect(trial.name).to eq("体験チーム")
    expect(other.reload.trial_team).to be_nil
    expect(owner.normal_teams).to be_empty
    expect(response).to redirect_to(team_records_path(trial))
    expect { start_trial }.not_to(change { counts })
    expect(response).to redirect_to(team_records_path(trial))
    expect(trial.memberships.count).to eq(7)
    expect(trial.records.order(updated_at: :desc).map(&:trial_sample_id))
      .to eq(%w[plant machine elephant rings party tidy complaint desk join])
    expect(trial.records.group(:origin, :status).count)
      .to eq(%w[direct_share completed] => 4, %w[consultation open] => 3, %w[consultation completed] => 2)
  end

  it "試した記録を再ログインと通常チーム作成の後も保持する" do
    sign_in(owner)
    start_trial
    trial = owner.reload.trial_team
    record = trial.trial_sample("elephant")
    expect(record.opened_by_membership.user).to eq(owner)
    delete session_path
    sign_in(owner)
    post teams_path, params: { user_id: owner.id, team: { name: "通常チーム" } }
    expect(owner.normal_teams.sole.records).to be_empty
    get account_path
    expect(response.body).to include("体験チームを再開する")
    expect { start_trial }.not_to(change { counts })
    expect(response).to redirect_to(team_records_path(trial))
    expect(trial.trial_sample("elephant")).to eq(record)
  end

  it "有効な招待が届いた場合は新規体験を開始せず、体験後に通常チームの招待を承認できる" do
    sign_in(owner)
    team = Team.create!(name: "通常チーム")
    issuer = team.memberships.create!(user: other, role: "representative", joined_at: Time.current)
    invitation = invite(issuer)
    expect { start_trial }.not_to change(Team, :count)
    expect(response).to redirect_to(account_path)
    delete personal_invitation_path(invitation), params: { user_id: owner.id }

    start_trial
    trial = owner.reload.trial_team
    invitation = invite(issuer)
    post accept_personal_invitation_path(invitation), params: { user_id: owner.id }
    expect(response).to redirect_to(team_welcome_path(team))
    expect(owner.normal_teams.sole).to eq(team)
    expect(owner.memberships.find_by!(team: team).role).to eq("member")
    start_trial
    expect(response).to redirect_to(team_records_path(trial))
  end

  it "架空の名義で投稿時刻・原文の版・採用箇所を保存する" do
    trial = PersonalTrial.start!(owner)
    rings = trial.trial_sample("rings")
    outcome = rings.outcome_entry
    expect(rings.created_at.in_time_zone("Tokyo").strftime("%F %R"))
      .to eq("#{trial.created_at.in_time_zone('Tokyo').to_date - 1} 18:32")
    expect(rings.replies.pluck(:published_at).max).to be < outcome.published_at
    expect(rings.progress_notes.sole.published_at).to be < outcome.published_at
    expect(outcome.latest_version.body).to include(TrialSamples.ring_example.fetch(:summary_result))
    expect(outcome.outcome_sources.pluck(:speaker_name)).to eq(%w[ミナ Candy ナオ ユイ])
    expect(outcome.summary_evidence.fetch("original_version_id")).to eq(rings.original_entry.latest_version.id)
    expected = [
      [ "棚にリングが8個あったよ。" ],
      [ "青いテープの2個は隣のクラス専用やで。" ],
      [ "受付の下も見てみて。", "予備を1個置いといたよ。" ],
      [ "受付にあった！", "棚の6個と合わせて7個そろったよ。" ]
    ]
    expect(ring_evidence(outcome)).to eq(expected)
    expect(trial.trial_completed_at).to be_nil
    members = trial.memberships.where.not(user: owner).includes(:user)
    expect(members.map(&:user)).to all(be_studio_sample)
  end

  it "練習の相談と返信を同じ日のそれぞれ異なる分に保存し、原文の版と一覧の更新日時を合わせる" do
    trial = PersonalTrial.start!(owner)
    practice = trial.trial_sample("elephant")
    entries = practice.record_entries.order(:id).includes(:latest_version)
    published = entries.map(&:published_at)
    day = trial.created_at.in_time_zone("Tokyo").to_date - 1
    expect(published.map { |time| time.in_time_zone("Tokyo").strftime("%F %R") })
      .to eq([ "#{day} 19:15", "#{day} 19:22", "#{day} 19:34" ])
    expect(entries.map { |entry| entry.latest_version.created_at }).to eq(published)
    expect(practice.created_at).to eq(published.first)
    expect(practice.updated_at).to eq(published.last)
    expect(trial.records.matching_keyword("腰の変化")).to be_empty
  end

  it "旧版の保存済み原文と根拠を、体験チームの再開で新しいサンプルに置き換えない" do
    trial = owner.create_trial_team!(name: "体験チーム")
    membership = trial.memberships.create!(user: owner, role: "member", joined_at: Time.current)
    old_post = StudioSamples::POSTS.find { |post| post.fetch(:id) == "rings" }.merge(
      progress: "受付にあった！とりあえず7個そろったので今日のクラスいけます！みんなありがとう〜🙏",
      summary: { body: "【結果】\n所定の数がそろいました。", parts: [ [ 0 ], [ 0 ], [ 0 ], [ 0, 1 ] ] }
    )
    StudioSamples.new(trial, posts: [ old_post ], practice_member: membership).install!
    outcome = trial.trial_sample("rings").outcome_entry
    expect { expect(PersonalTrial.start!(owner)).to eq(trial) }.not_to(change { counts })
    original_evidence = [
      [ "棚にはリングが8個ありました。" ], [ "青いテープの2個は隣のクラス専用です。" ],
      [ "受付に予備が1個あります。" ], [ "受付にあった！", "とりあえず7個そろったので今日のクラスいけます！" ]
    ]
    expect(ring_evidence(outcome.reload)).to eq(original_evidence)
  end

  it "相互の一覧、検索、要約、返信、投稿写真をURL指定しても読み書きできない" do
    foreign = PersonalTrial.start!(other)
    own = PersonalTrial.start!(owner)
    foreign_ring = foreign.trial_sample("rings")
    photo = Photo.store!(foreign.trial_sample("machine"), upload)
    sign_in(owner)
    get team_records_path(foreign), params: { q: "リング" }
    expect(response).to have_http_status(:not_found)
    get team_record_path(foreign, foreign_ring)
    expect(response).to have_http_status(:not_found)
    get team_record_path(own, foreign_ring)
    expect(response).to have_http_status(:not_found)
    get team_record_photo_path(foreign, photo.record, photo)
    expect(response).to have_http_status(:not_found)
    machine = foreign.trial_sample("machine")
    fields = { reply: { body: "テスト", submission_key: SecureRandom.uuid } }
    expect do
      post team_record_replies_path(foreign, machine), params: fields
    end.not_to change(RecordEntry, :count)
    expect(response).to have_http_status(:not_found)
  end

  it "招待リンク、招待IDとQRの照会・発行、作成済み招待の参加をサーバーで拒否する" do
    trial = PersonalTrial.start!(owner)
    issuer = trial.memberships.find_by!(user: owner)
    issuer.update!(role: "representative")
    sign_in(owner)
    get team_invitations_path(trial)
    expect(response).to have_http_status(:not_found)
    post team_invitations_path(trial)
    expect(response).to have_http_status(:not_found)
    %w[id qr].each do |kind|
      code = InvitationCode.issue!(other, kind: kind)
      expect(InvitationCode.preview(code.value, issuer)).to be_nil
      expect(PersonalInvitation.issue!(issuer, code)).to be_nil
      post preview_team_personal_invitations_path(trial), params: { invite_code: code.value }
      expect(response).to have_http_status(:not_found)
    end
    expect(TeamInvitation.issue!(issuer)).to be_nil
    legacy = TeamInvitation.create!(team: trial, issuer: issuer, token_digest: "test", expires_at: 1.day.from_now)
    personal = PersonalInvitation.create!(team: trial, issuer: issuer, recipient: other, expires_at: 1.day.from_now)
    expect(legacy.accept!(other)).to eq(:unavailable)
    expect(personal.accept!(other)).to eq(:unavailable)
    expect(other.memberships).to be_empty
  end

  it "体験チームの直接共有と練習用の相談には通常チームの提供予定案内を出さない" do
    trial = PersonalTrial.start!(owner)
    sign_in(owner)
    practice = trial.trial_sample("elephant")

    [ share_team_records_path(trial), new_team_record_outcome_path(trial, practice) ].each do |path|
      get path
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("polish-unavailable-note")
    end
  end

  it "通常のAI送信先に体験チームから直接POSTしても送信処理に入らない" do
    trial = PersonalTrial.start!(owner)
    practice = trial.trial_sample("elephant")
    sign_in(owner)
    expect(TextPolisher).not_to receive(:review)
    expect(TextPolisher::DailyQuota).not_to receive(:reserve!)
    post polish_share_team_records_path(trial), params: { direct_share: { body: "下書き" } }
    expect(response).to have_http_status(:not_found)
    post resolve_share_team_records_path(trial)
    expect(response).to have_http_status(:not_found)
    source = practice.replies.first.latest_version
    post preview_team_record_outcome_path(trial, practice), params: { outcome: { source_version_ids: [ source.id ] } }
    expect(response).to have_http_status(:not_found)
    post resolve_team_record_outcome_path(trial, practice)
    expect(response).to have_http_status(:not_found)
  end

  it "途中で保存できなかった時はすべて取り消し、再送で正常に作成できる" do
    sign_in(owner)
    allow(RecordEntry).to receive(:publish!).and_raise(ActiveRecord::RecordInvalid)
    expect { start_trial }.not_to(change { counts })
    expect(response).to redirect_to(account_path)
    expect(owner.reload.trial_team).to be_nil
    allow(RecordEntry).to receive(:publish!).and_call_original
    expect { start_trial }.to change(Record, :count).by(9)
  end

  it "共通カテゴリが未投入ならチームと架空のメンバーを取り消す" do
    sign_in(owner)
    Category.find_by!(team_id: nil, name: "お客様対応").destroy!
    expect { start_trial }.not_to(change { counts })
    expect(response).to redirect_to(account_path)
  end

  def counts
    [ Team, Membership, Category, User, Record, RecordEntry, HelpfulReaction, OutcomeSource ].map(&:count)
  end

  def ring_evidence(outcome)
    versions = outcome.outcome_sources.includes(:source_version).map(&:source_version)
    parts = TextPolisher::SectionPlan.sources(versions.map(&:body))
    parts.zip(outcome.summary_evidence.fetch("parts")).map do |source, indexes|
      source.fetch(:parts).values_at(*indexes).pluck(:text)
    end
  end

  def sign_in(user)
    post session_path, params: { email: user.email, password: user.password }
  end

  def start_trial(user = owner, **attributes)
    post personal_trial_path, params: attributes.merge(user_id: user.id)
  end

  def invite(issuer)
    PersonalInvitation.issue!(issuer, InvitationCode.issue!(owner))
  end

  def upload
    Rack::Test::UploadedFile.new(Rails.root.join("spec/fixtures/files/portrait_equipment.png"), "image/png")
  end
end
