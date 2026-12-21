require "rails_helper"

RSpec.describe "体験チームの記録から検索・完結を試す", type: :request do
  let(:user) { create(:user, email_verified_at: Time.current) }
  let(:trial) { PersonalTrial.start!(user) }
  let(:member) { trial.memberships.find_by!(user: user) }
  let(:practice) { trial.trial_sample("elephant") }
  let(:plant) { trial.trial_sample("plant") }
  let(:party) { trial.trial_sample("party") }

  before do
    %w[設備・備品 お客様対応].each { |name| Category.find_or_create_by!(team_id: nil, name: name) }
    post session_path, params: { email: user.email, password: user.password }
  end

  it "通常のキーワード検索と種類で絞り込み、例から絞り込みを解除できる" do
    get team_records_path(trial)
    expect(page.css(".record-card").count).to eq(9)
    expect(page.at_css(".record-card img")["alt"]).to eq("スタジオの入り口に飾った、白い鉢のモンステラ")
    expect(page.at_css(".guided-trial-challenge")).to be_present

    get team_records_path(trial), params: { q: "リング", kind: "open" }
    expect(page.css(".record-card")).to be_empty
    expect(page.at_css(".guided-trial-count").text).to eq("0件")
    expect(page.at_css(".guided-trial-challenge")).to be_nil
    follow_link("リフォーマー")
    machine = trial.trial_sample("machine")
    expect(page.at_css("#record_#{machine.id}")).to be_present
    follow_link(machine.title)
    expect(page.at_css("textarea[name='reply[body]']")).to be_present
    expect(link("チームの記録に戻る")["href"]).to end_with("#record_#{machine.id}")
  end

  it "リングの保存済み原文を比較し、練習用の相談を開く" do
    get team_records_path(trial), params: { q: "腰の変化" }
    expect(page.css(".record-card")).to be_empty
    expect do
      get team_records_path(trial), params: { q: "リング" }
    end.not_to change(RecordEntry, :count)
    expect(page.css(".record-card").count).to eq(2)
    ring_card = page.at_css(".record-card")
    expect(ring_card.at_css("h2").text).to include("棚のリング")
    expect(ring_card.at_css(".record-summary").text).to include("青いテープの2個は隣のクラス専用です。")
    expect(ring_card.at_css(".guided-trial-example").text).to include("ミナ", "Candy", "ナオ", "ユイ", "相談者・対応メモ")

    follow_link("仲間からの返信を見る")
    expect(page.at_css("h1").text.strip).to eq("練習用の相談")
    expect(page.at_css("#outcome_body").text.strip).to be_empty
    expect(response.body).to include("横から見てほしかったら声かけて〜！")
  end

  it "『整う』の説明を通ったことだけを本人の体験に保存する" do
    get team_records_path(trial), params: { q: "リング" }
    expect(page.at_css("[data-trial-progress-polish]").text).to eq("② まとめる")
    expect(trial.reload.trial_terminology_explained_at).to be_nil

    post team_trial_terminology_path(trial)
    expect(response).to have_http_status(:no_content)
    explained_at = trial.reload.trial_terminology_explained_at
    expect(explained_at).to be_present
    expect(trial.trial_completed_at).to be_nil
    expect(practice).not_to be_completed
    expect { post team_trial_terminology_path(trial) }.not_to(change { trial.reload.trial_terminology_explained_at })

    delete session_path
    post session_path, params: { email: user.email, password: user.password }
    paths = [
      team_records_path(trial), team_record_path(trial, practice), new_team_record_outcome_path(trial, practice)
    ]
    paths.each do |path|
      get path
      expect(page.at_css("[data-trial-progress-polish]").text).to eq("② 整う")
    end
  end

  it "別のユーザーの体験チームや通常チームの進捗は変更できない" do
    other_trial = PersonalTrial.start!(create(:user, email_verified_at: Time.current))
    post team_trial_terminology_path(other_trial)
    expect(response).to have_http_status(:not_found)
    expect(other_trial.reload.trial_terminology_explained_at).to be_nil

    normal_team = Team.create!(name: "通常チーム")
    normal_team.memberships.create!(user: user, role: "member", joined_at: Time.current, welcome_seen_at: Time.current)
    post team_trial_terminology_path(normal_team)
    expect(response).to have_http_status(:not_found)
    expect(normal_team.reload.trial_terminology_explained_at).to be_nil
  end

  it "練習用の結果を一度保存し、実際の検索で見つける" do
    get new_team_record_outcome_path(trial, practice)
    submit = outcome_form
    post_outcome(submit, "　")
    expect(response).to have_http_status(:unprocessable_content)
    expect(page.at_css("#outcome-error").text).to include("対応結果を入力")
    expect(practice.reload).not_to be_completed

    answer = TrialSamples.practice(:example_answer)
    expect { post_outcome(submit, answer) }.to change(RecordEntry, :count).by(1)
    follow_redirect!
    expect_saved_practice(answer)
    expect(trial_stage).to eq("③ 残す")
    expect(response.body).to include("ナオさんになって記録を探す", "数日後")
    expect { post_outcome(submit, answer) }.not_to change(RecordEntry, :count)
    follow_redirect!
    expect(page.at_css(".guided-trial-saved-heading")).to be_nil
    submit_practice_search
    expect(page.at_css("#q")["value"]).to eq("エレファント")
    expect(page.at_css("#record_#{practice.id} h2 mark").text).to eq("エレファント")
    expect(page.css(".record-card").count).to eq(2)
    expect_sample_discovery
    follow_link("検索を解除")
    expect(page.at_css(".guided-trial-challenge")).to be_nil
    expect(response.body).not_to include("あなたの記録が見つかりました！")
    get team_records_path(trial, q: "腰の変化")
    expect(page.css(".record-card").count).to eq(1)
  end

  it "JavaScriptなしでも結びから既存の観葉植物と忘年会の共有を順に読める" do
    discover_practice
    teaser = page.at_css("a.trial-epilogue-link")
    expect(teaser.text).to include("「整う」とユイさんの物語（動画・45秒）")
    expect(teaser["href"]).to eq(team_record_path(trial, plant, trial_epilogue: 1))
    expect { get teaser["href"] }.not_to change(Record, :count)
    expect(page.at_css("main")["data-scene"]).to eq("plant")
    expect_plant_photo
    expect(page.at_css(".trial-epilogue-body p").text).to eq(plant.outcome_entry.latest_version.body)
    expect_epilogue_comments(plant)
    expect(page.at_css('[data-trial-marker="plant"]').text).to eq("毎朝、葉っぱ拭いてる")
    expect(link("体験の結びに戻る")["href"]).to eq(
      team_records_path(trial, find_record: practice.id, trial_result: 1, anchor: "trial-ending")
    )

    invitation = page.at_css('[data-trial-guide-step="plant-party"] > a')
    expect(invitation.text).to include("忘年会のお知らせを見る")
    expect(page.at_css("#trial-guide-plant-party")["aria-hidden"]).to eq("true")
    get invitation["href"]
    expect(page.at_css("main")["data-scene"]).to eq("party")
    expect(page.at_css("[data-trial-guide-step]")).to be_nil
    expect(page.at_css(".trial-epilogue-body p").text).to eq(party.outcome_entry.latest_version.body)
    expect_epilogue_comments(party)
    expect(page.at_css('[data-trial-marker="party"]').text).to eq("ユイちゃんの分は先に確保しとくわ")
    expect(page.text).to include("からあげ残しといて〜", "誰かの顔が浮かびましたか？")
    expect(link("自分のチームを作る")["href"]).to eq(new_team_path)
    expect(link("招待されたチームに参加する")["href"]).to eq(account_path(code: 1))
  end

  it "忘年会から葉っぱの共有や記録一覧へ戻れ、通常の投稿詳細でコメントできる" do
    discover_practice
    get team_record_path(trial, party, trial_epilogue: 1)
    expect(link("チームの記録に戻る")["href"]).to eq(team_records_path(trial))
    expect(link("この投稿を開く")["href"]).to eq(team_record_path(trial, party))
    follow_link("葉っぱの話へ戻る")
    expect(page.at_css("main")["data-scene"]).to eq("plant")
    follow_link("この投稿を開く")
    expect(page.at_css(".trial-epilogue")).to be_nil
    expect(page.at_css(".record-outcome").text).to include(plant.outcome_entry.latest_version.body)
    expect(page.at_css("textarea[name='addendum[body]']")).to be_present
  end

  it "観葉植物の投稿に付けたいいねは忘年会から戻っても残り、取り消せる" do
    discover_practice
    plant_url = page.at_css("a.trial-epilogue-link")["href"]
    get plant_url
    expect(epilogue_counts).to eq(%w[4件 2件])
    plant_post = page.at_css(".record-helpful")
    plant_like = plant_post.at_css("form")["action"]
    expect { post plant_like }.to change(HelpfulReaction, :count).by(1)
    expect(response).to have_http_status(:see_other)
    follow_redirect!
    expect(page.at_css("main")["data-scene"]).to eq("plant")
    expect(epilogue_counts).to eq(%w[5件 2件])
    party_url = page.at_css('[data-trial-guide-step="plant-party"] > a')["href"]
    get party_url
    follow_link("葉っぱの話へ戻る")
    expect(epilogue_counts).to eq(%w[5件 2件])
    expect(page.at_css(".record-helpful button").text.strip).to eq("取り消す")
    expect(page.at_css(".record-helpful button")["aria-label"]).to eq("いいねを取り消す")
    delete plant_like, headers: { "ACCEPT" => "text/vnd.turbo-stream.html" }
    expect(page.css("turbo-stream").map { |stream| stream["target"] }).to eq([ plant_post["id"] ])
    expect(page.at_css(".record-helpful-number").text).to eq("4件")
    get plant_url
    expect(epilogue_counts).to eq(%w[4件 2件])
    expect(page.at_css(".record-helpful button").text.strip).to eq("いいね")
    expect(page.at_css('[data-trial-guide-step="plant-party"] > a')["href"]).to eq(party_url)
  end

  it "忘年会のコメントへのいいねは元の投稿や別のコメントに影響せず再読み込み後も残る" do
    discover_practice
    party_url = team_record_path(trial, party, trial_epilogue: 1)
    get party_url
    expect(epilogue_counts).to eq(%w[5件 0件 1件])
    party_comment = page.at_css(".trial-epilogue-comment .record-helpful")
    party_like = party_comment.at_css("form")["action"]
    post party_like, headers: { "ACCEPT" => "text/vnd.turbo-stream.html" }
    expect(page.css("turbo-stream").map { |stream| stream["target"] }).to eq([ party_comment["id"] ])
    expect(page.at_css(".record-helpful-number").text).to eq("1件")
    get party_url
    expect(epilogue_counts).to eq(%w[5件 1件 1件])
    delete party_like
    follow_redirect!
    expect(epilogue_counts).to eq(%w[5件 0件 1件])
  end

  it "再検索前の直リンクや対象外の記録では演出を出さず、他人の体験は表示しない" do
    get team_record_path(trial, plant, trial_epilogue: 1)
    expect(page.at_css(".trial-epilogue")).to be_nil
    discover_practice
    get team_record_path(trial, practice, trial_epilogue: 1)
    expect(page.at_css(".trial-epilogue")).to be_nil
    other = PersonalTrial.start!(create(:user, email_verified_at: Time.current))
    other_plant = other.trial_sample("plant")
    get team_record_path(other, other_plant, trial_epilogue: 1)
    expect(response).to have_http_status(:not_found)
    get team_record_path(trial, other_plant, trial_epilogue: 1)
    expect(response).to have_http_status(:not_found)
    other_like_path = team_record_entry_helpful_reaction_path(
      other, other_plant, other_plant.outcome_entry, from: "trial_epilogue"
    )
    expect { post other_like_path }.not_to change(HelpfulReaction, :count)
    expect(response).to have_http_status(:not_found)
  end

  it "片方の共有がない体験では今までどおり記録一覧に戻る" do
    party.update_column(:submission_key, SecureRandom.uuid)
    discover_practice
    expect(page.at_css("a.trial-epilogue-link")).to be_nil
    expect(page.at_css("video")).to be_nil
    expect(link("もう少し体験する")["href"]).to eq(team_records_path(trial))
    follow_link("もう少し体験する")
    expect(page.at_css(".trial-epilogue")).to be_nil
  end

  it "新しい相談と返信例を分け、完結後も投稿した相談に戻る" do
    authored = new_consultation("試した結果を相談したい")
    get team_record_path(trial, authored)
    expect(response.body).to include("架空のメンバーから新しい返信は届きません。")
    expect(page.at_css(".guided-trial-manual")["open"]).to be_nil
    follow_link("返信が届いた例を見る")
    expect(link("投稿した相談に戻る")["href"]).to eq(team_record_path(trial, authored))
    post_outcome(outcome_form, "横から見てもらったら、動きの違いに気づけました！")
    follow_redirect!
    expect(page.at_css(".guided-trial-saved-heading").text).to eq("✨ あなたの経験が、チームの知識になりました！")
    follow_link("投稿した相談に戻る")
    expect(authored.reload.status).to eq("open")
    expect(authored.replies).to be_empty
    expect(authored.original_entry.latest_version.body).to eq("試した結果を相談したい")
    follow_link("完結した例を見る")
    submit_practice_search
    expect(page.at_css("#q")["value"]).to eq("エレファント")
    expect(page.at_css("#record_#{practice.id}").text).to include("横から見てもらったら、動きの違いに気づけました！")
    expect(page.at_css('.guided-trial-ending [data-trial-line="opening"]').text).to eq("困ったときに、チームの記録を探せます。")
    expect(page.at_css(".guided-trial-nao-quote").text).to eq("同じ悩みの記録、ここにあったんや。残してくれてありがとう！")
    expect(link("招待されたチームに参加する")["href"]).to eq(account_path(code: 1))
  end

  it "記号や絵文字を文字どおりに検索し、本文をHTMLとして表示しない" do
    own = new_consultation("入力した記号を扱う相談")
    other = new_consultation("共有の記号を扱う相談")
    answer = "%_👩‍🏫<b>短い文</b>、続きです"
    [ own, other ].each do |record|
      expect(record.complete_consultation!(membership: member, body: answer)).to eq(:completed)
    end
    get team_records_path(trial), params: { find_record: own.id }
    expect(page.css(".record-card").count).to eq(2)
    expect(page.at_css("#record_#{own.id} mark").text).to start_with("%_👩‍🏫<b>")
    expect(page.css(".record-card mark b")).to be_empty
    expect(response.body).not_to include("あなたの記録が見つかりました！")
    get team_records_path(trial), params: { find_record: own.id, q: "無関係" }
    expect(response.body).not_to include("あなたの記録が見つかりました！")
  end

  it "対応結果の検索語を後続のリンクに埋め込まず、記録の詳細と一覧を往復できる" do
    consultation = new_consultation("参照から検索する相談")
    expect(consultation.complete_consultation!(membership: member, body: "ResultProbe。後続のURLに入れない")).to eq(:completed)
    get team_records_path(trial, find_record: consultation.id)
    expect(page.at_css("#q")["value"]).to eq("ResultProbe")
    urls = page.css("a[href], form[action]").map { |node| node["href"] || node["action"] }
    expect(urls.grep(/ResultProbe/)).to be_empty

    follow_link("表題順")
    expect(page.at_css("#q")["value"]).to eq("ResultProbe")
    follow_link("完結")
    expect(page.css(".record-card").size).to eq(1)
    follow_link(consultation.title)
    follow_link("チームの記録に戻る")
    expect(page.at_css("#q")["value"]).to eq("ResultProbe")
    follow_link("検索を解除")
    expect(page.at_css("#q")["value"]).to be_blank
  end

  it "検索欄の未編集の送信では記録IDを維持し、手入力だけ通常の検索に切り替える" do
    consultation = new_consultation("再検索を確認する相談")
    expect(consultation.complete_consultation!(membership: member, body: "ResultProbe。未編集のまま再送信")).to eq(:completed)
    get team_records_path(trial, find_record: consultation.id, sort: "title")
    path, fields = outcome_search_form
    expect(path).to eq(search_result_team_records_path(trial))

    post path, params: fields
    expect(response).to redirect_to(team_records_path(trial, find_record: consultation.id, sort: "title"))
    follow_redirect!
    expect(page.at_css("#q")["value"]).to eq("ResultProbe")
    post path, params: fields.merge("q" => "リング")
    expect(response).to redirect_to(team_records_path(trial, q: "リング", sort: "title"))
    follow_redirect!
    expect(page.css(".record-card").size).to eq(2)
    post path, params: fields.merge("q" => "")
    expect(response).to redirect_to(team_records_path(trial, sort: "title"))
  end

  it "訂正前のフォームを未編集で送信しても旧結果の語をリダイレクトに載せない" do
    consultation = new_consultation("訂正履歴のある相談")
    expect(consultation.complete_consultation!(membership: member, body: "Previous。訂正前")).to eq(:completed)
    outcome = consultation.reload.outcome_entry
    get team_records_path(trial, find_record: consultation.id)
    path, fields = outcome_search_form

    patch team_record_entry_correction_path(trial, consultation, outcome, find_record: consultation.id),
          params: { correction: { body: "Current。訂正後", base_version: 1 } }
    expect(response).to redirect_to(team_record_path(trial, consultation, find_record: consultation.id))
    post path, params: fields
    expect(response).to redirect_to(team_records_path(trial, find_record: consultation.id))
    follow_redirect!
    expect(page.at_css("#q")["value"]).to eq("Current")
  end

  it "体験記録の前後に案内を出し、別の一致カードが先にある場合も順番を保つ" do
    text = "ミナさんに教えてもらった声かけを試してみました。お客様自身でこしのへんかに気づいてもらえました。"
    complete_practice(text)
    first = new_consultation("エレファントの別の記録")
    get team_records_path(trial, find_record: practice.id)
    expect(page.css(".record-card").size).to eq(3)
    expect(page.at_css("#trial-found-record")).to be_nil
    expect(trial_stage).to eq("③ 残す")
    get team_record_path(trial, practice)
    submit_practice_search

    cards = page.css(".record-card").map { |node| node["id"] }
    expect(cards.first).to eq("record_#{first.id}")
    expect(cards.count("record_#{practice.id}")).to eq(1)
    expect(page.at_css("#record_#{practice.id} .record-summary").text).to include(text)
    expect(page.at_css("#trial-found-record").next_element["id"]).to eq("record_#{practice.id}")
    expect(page.at_css("#record_#{practice.id}").next_element.text).to include("それが、ナレハブです。")
    expect(page.css("#record_#{practice.id} .record-helpful")).to be_empty
    get team_records_path(trial)
    expect(page.css("#record_#{practice.id} .record-helpful")).to be_empty

    get team_records_path(trial, find_record: practice.id, trial_result: "1", kind: "shared")
    expect(page.css(".record-card").size).to eq(1)
    expect(page.at_css("#trial-found-record")).to be_nil
    get team_records_path(trial, find_record: practice.id)
    expect(page.at_css("#trial-found-record")).to be_nil
    get team_records_path(trial, q: "エレファント")
    expect(page.at_css("#trial-found-record")).to be_nil
  end

  %i[legacy_example_answer example_answer].each do |example|
    it "#{example} を旧フォームで送信しても生成語をログやLocationに載せない" do
      complete_practice(TrialSamples.practice(example))
      url = team_records_path(trial, find_record: practice.id)
      get url
      path, fields = outcome_search_form
      expect(fields["q"]).to eq("エレファント")
      expect(fields["search_format"]).to eq("current")

      old_fields = fields.except("search_format").merge("q" => "腰の変化")
      log = capture_request_logs { post path, params: old_fields }
      expect(response).to redirect_to(url)
      expect(log).not_to include("腰の変化", URI.encode_www_form_component("腰の変化"))
      post path, params: fields.merge("q" => "腰の変化")
      expect(response).to redirect_to(team_records_path(trial, q: "腰の変化"))
    end
  end

  it "再ログイン後は発見済みだけを示し、検索の導線を踏んでいないページでは成功案内を出さない" do
    complete_practice(TrialSamples.practice(:example_answer))
    get team_record_path(trial, practice)
    submit_practice_search
    delete session_path
    post session_path, params: { email: user.email, password: user.password }
    get team_records_path(trial, find_record: practice.id, trial_result: "1")
    expect(trial_stage).to eq("✓ 完了")
    expect(page.at_css("#trial-found-record")).to be_nil
    get team_record_path(trial, practice)
    expect(trial_stage).to eq("✓ 完了")
    expect(page.at_css(".guided-trial-saved-heading")).to be_nil
  end

  it "本人の練習用の対応結果にはリアクションを保存しない" do
    complete_practice(TrialSamples.practice(:example_answer))
    outcome = practice.outcome_entry
    expect do
      post team_record_entry_helpful_reaction_path(trial, practice, outcome)
    end.not_to change(HelpfulReaction, :count)
    expect(response).to have_http_status(:not_found)
  end

  it "古い自由入力フォームも、訂正前の版から本文由来の語を判定して再検索する" do
    complete_practice("横から見てもらったら、違いに気づきました。")
    url = team_records_path(trial, find_record: practice.id)
    get url
    path, fields = outcome_search_form
    outcome = practice.reload.outcome_entry
    patch team_record_entry_correction_path(trial, practice, outcome),
          params: { correction: { body: "別の結果", base_version: 1 } }
    post path, params: fields.except("search_format").merge("q" => "横から見てもらったら")
    expect(response).to redirect_to(url)
    follow_redirect!
    expect(page.at_css("#q")["value"]).to eq("エレファント")
    expect(page.at_css("#record_#{practice.id}").text).to include("別の結果")
  end

  it "再検索後のリアクションや検索結果からの戻り先に本文由来の語を残さない" do
    consultation = new_consultation("再検索から反応する相談")
    expect(consultation.complete_consultation!(membership: member, body: "ResultProbe。反応を追加")).to eq(:completed)
    options = { find_record: consultation.id }
    get team_records_path(trial, options)
    reaction = page.at_css(".record-card .record-helpful form")
    expect(reaction["action"]).not_to include("ResultProbe")
    post reaction["action"]
    expect(response).to redirect_to(team_records_path(trial, options.merge(anchor: "record_#{consultation.id}")))
    follow_redirect!
    expect(page.at_css("#q")["value"]).to eq("ResultProbe")
  end

  it "再検索のリクエスト開始・パラメータ・SQL・リダイレクトのログに生成語を残さない" do
    consultation = new_consultation("再検索のログを確認する相談")
    keyword = "q#{SecureRandom.hex(5)}"
    expect(consultation.complete_consultation!(membership: member, body: "#{keyword}。合成の検索語")).to eq(:completed)
    url = team_records_path(trial, find_record: consultation.id)

    log = capture_request_logs do
      get url
      expect(page.at_css("#q")["value"]).to eq(keyword)
      path, fields = outcome_search_form
      post path, params: fields
      expect(response).to redirect_to(url)
      follow_redirect!
    end
    expect(page.css(".record-card").size).to eq(1)
    expect(log.include?("Started GET")).to be(true)
    expect(log.include?("\"q\"=>\"[FILTERED]\"")).to be(true)
    expect(log.include?('["q", "[FILTERED]"]')).to be(true)
    expect(log.include?("Redirected to")).to be(true)
    expect(log.include?(keyword)).to be(false), "対応結果から生成した検索語がログに残っています"
  end

  it "別の利用者の体験チームや別チームの記録IDを再検索に使用できない" do
    other_user = create(:user, email_verified_at: Time.current)
    other_trial = PersonalTrial.start!(other_user)
    other_member = other_trial.memberships.find_by!(user: other_user)
    other_record = new_consultation("別の体験の相談", membership: other_member)
    expect(other_record.complete_consultation!(membership: other_member, body: "OtherResult。別の体験")).to eq(:completed)
    version = other_record.reload.outcome_entry.latest_version
    fields = { find_record: other_record.id, outcome_version_id: version.id, q: "OtherResult" }

    get team_records_path(trial, find_record: other_record.id)
    expect(page.at_css("#q")["value"]).to be_blank
    expect(response.body).not_to include("OtherResult")
    post search_result_team_records_path(trial), params: fields
    expect(response).to have_http_status(:not_found)
    get team_records_path(other_trial, find_record: other_record.id)
    expect(response).to have_http_status(:not_found)
    post search_result_team_records_path(other_trial), params: fields
    expect(response).to have_http_status(:not_found)
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def expect_plant_photo
    photo = page.at_css(".trial-epilogue-body > :first-child")
    expect(photo.name).to eq("img")
    expect(photo["alt"]).to eq("スタジオの入り口に飾った、白い鉢のモンステラ")
    expect(photo["src"]).to match(%r{/trial-plant(?:-[a-f0-9]+)?\.jpg\z})
  end

  def expect_epilogue_comments(record)
    expected = record.addenda.reverse.map { |entry| [ entry.author_signature, entry.latest_version.body ] }
    expect(epilogue_comments).to eq(expected)
  end

  def epilogue_comments
    page.css(".trial-epilogue-comment").map { |node| [ node.at_css("strong").text, node.at_css("p").text ] }
  end

  def epilogue_counts
    page.css(".trial-epilogue .record-helpful-number").map(&:text)
  end

  def expect_saved_practice(answer)
    expect(page.at_css(".guided-trial-saved-heading").text).to eq("✨ あなたの経験が、チームの知識になりました！")
    expect(response.body).to include(answer, practice.outcome_entry.published_at.iso8601)
  end

  def trial_stage
    page.at_css('main > .guided-trial-progress [aria-current="step"], #trial-found-record [aria-current="step"]').text
  end

  def expect_sample_discovery
    document = page
    expect(document.css(".records-result-count").map(&:text)).to eq([ "2件" ])
    expect(trial_stage).to eq("✓ 完了")
    expect(document.text).to include("あなたの記録が見つかりました！", "あなたの体験記録",
                                     "最初と今でどう違うか、私も聞いてみよ。ありがとう！")
  end

  def link(text)
    page.css("a").find { |element| element.text.strip == text }
  end

  def follow_link(text)
    get link(text)["href"]
  end

  def outcome_form
    form = page.at_css("#outcome_body").ancestors("form").first
    [ form["action"], form.at_css("input[name='outcome[reply_review]']")["value"] ]
  end

  def outcome_search_form
    form = page.at_css("form[role='search']")
    [ form["action"], submitted_form_fields(form) ]
  end

  def discover_practice
    get new_team_record_outcome_path(trial, practice)
    post_outcome(outcome_form, TrialSamples.practice(:example_answer))
    follow_redirect!
    submit_practice_search
  end

  def submit_practice_search
    form = page.at_css("form input[name='from_trial_result']").ancestors("form").first
    post form["action"], params: submitted_form_fields(form)
    expect(response).to redirect_to(team_records_path(trial, find_record: practice.id, trial_result: "1"))
    follow_redirect!
  end

  def submitted_form_fields(form)
    form.css("input[name][value]").to_h { |field| [ field["name"], field["value"] ] }
  end

  def post_outcome(submit, text)
    path, review = submit
    post path, params: { outcome: { body: text, reply_review: review } }
  end

  def complete_practice(text)
    get new_team_record_outcome_path(trial, practice)
    post_outcome(outcome_form, text)
    expect(practice.reload.outcome_entry.latest_version.body).to eq(text)
  end

  def new_consultation(body, membership: member)
    ConsultationForm.new(category_id: Category.find_by!(team_id: nil, name: "設備・備品").id,
                         submission_key: SecureRandom.uuid, title: body, body: body).save!(membership)
  end
end
