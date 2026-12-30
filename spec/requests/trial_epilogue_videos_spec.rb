require "rails_helper"

RSpec.describe "本人専用の体験の結びの動画", type: :request do
  let(:owner) { create(:user, email_verified_at: Time.current) }
  let(:trial) { PersonalTrial.start!(owner) }
  let(:practice) { trial.trial_sample(TrialSamples.practice(:id)) }
  let(:video_path) { team_trial_epilogue_video_path(trial) }
  let(:video_file) { Rails.root.join("app/media/narehub-epilogue.mp4") }
  let(:video_size) { video_file.size }
  let(:compact_path) { team_trial_epilogue_video_path(trial, rendition: "compact") }
  let(:compact_file) { Rails.root.join("app/media/narehub-epilogue-720p.mp4") }

  before do
    %w[設備・備品 お客様対応].each { |name| Category.find_or_create_by!(team_id: nil, name: name) }
  end

  it "軽量版も進捗確認済みの本人にだけ配信する" do
    get compact_path, headers: { "Range" => "bytes=0-1" }
    expect(response).to redirect_to(new_session_path)

    sign_in(owner)
    complete_practice
    get compact_path, headers: { "Range" => "bytes=0-1" }
    expect(response).to have_http_status(:not_found)

    discover_practice
    head compact_path
    expect(response).to have_http_status(:ok)
    expect(response.headers["Content-Length"]).to eq(compact_file.size.to_s)
    expect(response.body).to be_empty

    get team_trial_epilogue_video_path(trial, rendition: "unknown")
    expect(response).to have_http_status(:not_found)
    get "/assets/narehub-epilogue-720p.mp4"
    expect(response).to have_http_status(:not_found)

    delete session_path
    sign_in(create(:user, email_verified_at: Time.current))
    get compact_path, headers: { "Range" => "bytes=0-1" }
    expect(response).to have_http_status(:not_found)
  end

  it "軽量版の先頭と末尾からのバイト範囲に応答する" do
    sign_in(owner)
    complete_practice
    discover_practice
    size = compact_file.size

    get compact_path, headers: { "Range" => "bytes=0-1" }
    expect(response).to have_http_status(:partial_content)
    expect(response.media_type).to eq("video/mp4")
    expect(response.headers["Accept-Ranges"]).to eq("bytes")
    expect(response.headers["Content-Range"]).to eq("bytes 0-1/#{size}")
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(response.headers["Cross-Origin-Resource-Policy"]).to eq("same-origin")
    expect(response.body.b).to eq(File.binread(compact_file, 2))

    get compact_path, headers: { "Range" => "bytes=-64" }
    expect(response).to have_http_status(:partial_content)
    expect(response.headers["Content-Range"]).to eq("bytes #{size - 64}-#{size - 1}/#{size}")
    expect(response.body.b).to eq(File.binread(compact_file, 64, size - 64))

    get compact_path, headers: { "Range" => "bytes=#{size}-" }
    expect(response).to have_http_status(:range_not_satisfiable)
    expect(response.headers["Content-Range"]).to eq("bytes */#{size}")
  end

  it "本人が完結と再検索を終えるまで原本を配信しない" do
    get video_path
    expect(response).to redirect_to(new_session_path)
    expect(response.headers["Cache-Control"]).to include("no-store")

    sign_in(owner)
    get video_path
    expect(response).to have_http_status(:not_found)

    complete_practice
    get video_path, headers: { "Range" => "bytes=0-31" }
    expect(response).to have_http_status(:not_found)
    expect(response.headers["Content-Range"]).to be_nil

    discover_practice
    get video_path
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq("video/mp4")
    expect(response.headers["Accept-Ranges"]).to eq("bytes")
    expect(response.headers["Content-Length"]).to eq(video_size.to_s)
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(response.headers["Cross-Origin-Resource-Policy"]).to eq("same-origin")
    original_digest = "54935ec1f4b14b2d76daa55efd65bfdc9a2792c2da4fa62bb41fc8f246a8fe31"
    expect(Digest::SHA256.hexdigest(response.body)).to eq(original_digest)
  end

  it "動画のサイズを本文なしで返し、任意の位置と末尾のバイト範囲を配信する" do
    sign_in(owner)
    complete_practice
    discover_practice

    head video_path
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq("video/mp4")
    expect(response.headers["Content-Length"]).to eq(video_size.to_s)
    expect(response.body).to be_empty

    get video_path, headers: { "Range" => "bytes=65536-65567" }
    expect(response).to have_http_status(:partial_content)
    expect(response.media_type).to eq("video/mp4")
    expect(response.headers["Content-Range"]).to eq("bytes 65536-65567/#{video_size}")
    expect(response.headers["Content-Length"]).to eq("32")
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(response.body.b).to eq(File.binread(video_file, 32, 65_536))

    get video_path, headers: { "Range" => "bytes=-64" }
    expect(response).to have_http_status(:partial_content)
    expect(response.headers["Content-Range"]).to eq("bytes #{video_size - 64}-#{video_size - 1}/#{video_size}")
    expect(response.body.b).to eq(File.binread(video_file, 64, video_size - 64))

    get video_path, headers: { "Range" => "bytes=#{video_size}-" }
    expect(response).to have_http_status(:range_not_satisfiable)
    expect(response.headers["Content-Range"]).to eq("bytes */#{video_size}")
  end

  it "未所属の利用者、通常チーム、共有が片方ない体験や静的URLには配信しない" do
    sign_in(owner)
    complete_practice
    discover_practice
    normal = Team.create!(name: "通常チーム")
    normal.memberships.create!(user: owner, role: "representative", joined_at: Time.current,
                               welcome_seen_at: Time.current)
    get team_trial_epilogue_video_path(normal)
    expect(response).to have_http_status(:not_found)

    get "/narehub-epilogue.mp4"
    expect(response).to have_http_status(:not_found)
    get "/assets/narehub-epilogue.mp4"
    expect(response).to have_http_status(:not_found)

    other = create(:user, email_verified_at: Time.current)
    get team_trial_epilogue_video_path(PersonalTrial.start!(other)), headers: { "Range" => "bytes=0-31" }
    expect(response).to have_http_status(:not_found)
    delete session_path
    sign_in(other)
    get video_path, headers: { "Range" => "bytes=0-31" }
    expect(response).to have_http_status(:not_found)

    delete session_path
    sign_in(owner)
    trial.trial_sample("party").update_column(:submission_key, SecureRandom.uuid)
    head video_path
    expect(response).to have_http_status(:not_found)
  end

  def sign_in(user)
    post session_path, params: { email: user.email, password: user.password }
  end

  def complete_practice
    review = OutcomeReplyReview.issue(practice, practice.opened_by_membership, practice.replies)
    post team_record_outcome_path(trial, practice), params: {
      outcome: { body: TrialSamples.practice(:example_answer), reply_review: review }
    }
    expect(practice.reload).to be_completed
  end

  def discover_practice
    record_id = practice.id
    post search_result_team_records_path(trial), params: {
      from_trial_result: "1", find_record: record_id, outcome_version_id: practice.outcome_entry.latest_version.id
    }
    expect(response).to redirect_to(team_records_path(trial, find_record: record_id, trial_result: "1"))
    follow_redirect!
  end
end
