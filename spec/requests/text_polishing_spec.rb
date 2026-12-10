require "rails_helper"

RSpec.describe "原文と「整う」の掲載案を見比べて保存する", type: :request do
  let(:team) { Team.create!(name: "設備の担当チーム") }
  let(:owner) { join(team, "ユイ") }
  let(:colleague) { join(team, "ミナ") }
  let(:category) { Category.find_or_create_by!(name: "設備・備品") }
  let(:extra) { Category.find_or_create_by!(name: "お客様対応") }
  let(:adapter) { spy("文章を整えるテスト用の応答") }
  let(:manual) { "購入店に問い合わせて交換窓口が分かりました。部品はまだ交換していません。" }

  adapter_failures = {
    Timeout::Error => TextPolisher::Timeout,
    TextPolisher::QuotaExceeded => TextPolisher::QuotaExceeded,
    IOError => TextPolisher::ConnectionFailed
  }

  before do
    allow(TextPolisher).to receive(:adapter).and_return(adapter)
    log_in(owner)
  end

  context "相談完結" do
    let(:record) { consultation(owner) }
    let!(:reply) { publish(record, colleague, "reply", "メーカーに交換を依頼してみてはどうでしょう。") }
    let!(:memo) { publish(record, owner, "progress", "購入店に電話し、窓口からの回答を待っています。") }
    let(:reply_body) { reply.latest_version.body }
    let(:memo_body) { memo.latest_version.body }
    let(:versions) { [ reply.latest_version.id, memo.latest_version.id ] }
    let(:proposals) { [ "メーカーに交換を依頼するのはどうでしょうか。", "購入店に電話し、回答待ちです。" ] }

    after { record.photo&.image&.purge }

    it "本人が選んだ版の本文だけを一度送り、編集した掲載案の採用後も当時の本文と発言者を読める" do
      add_unselected_material
      fields = outcome_input
      expect(adapter).not_to have_received(:call)
      allow(adapter).to receive(:call).with(texts: [ reply_body, memo_body ]).and_return(proposals)
      expect { preview_outcome(fields) }.not_to change(OutcomeSource, :count)
      expect(adapter).to have_received(:call).with(texts: [ reply_body, memo_body ]).once
      expect(page.text).to include(owner.user.display_name, colleague.user.display_name)
      expect(textarea_values("outcome[proposed_texts][]")).to eq(proposals)
      expect(record.reload.status).to eq("open")

      edited = [ proposals.first, "購入店へ電話しました。交換窓口からの返事を待っています。" ]
      adopted = fields.merge(adopt: "1", preview_token: value("outcome[preview_token]"), proposed_texts: edited)
      2.times { complete(adopted) }
      expect(response).to have_http_status(:see_other)
      expected = "ミナ（仲間の返信）\n#{edited.first}\n\nユイ（対応メモ）\n#{edited.last}"
      expect(record.reload.outcome_entry.published_version.body).to eq(expected)
      expect(OutcomeSource.order(:position).pluck(:source_version_id, :adopted_text)).to eq(versions.zip(edited))

      reply.correct_body!(member: colleague, body: "現在の返信内容です。", base_version: 1)
      colleague.user.update!(display_name: "新しい表示名")
      get team_record_path(team, record)
      source_items = page.css("section.record-outcome-sources li")
      expect(source_items.size).to eq(2)
      expect(source_items.first.text).to include("ミナ", "仲間の返信", "第1版", reply_body, edited.first)
      expect(source_items.last.text).to include("ユイ", "対応メモ", "第1版", memo_body, edited.last)
    end

    adapter_failures.each do |failure, public_error|
      it "#{failure.name.demodulize}でも選択した版・本人の本文が残り、原文の確定は再送しても1件" do
        fields = outcome_input
        allow(adapter).to receive(:call).and_raise(failure.new("テスト用の内部通信情報"))
        preview_outcome(fields)
        expect(response).to have_http_status(:unprocessable_content)
        expect(page.at_css("[role=alert]").text.strip).to eq(public_error.new.message)
        expect(textarea_values("outcome[body]")).to eq([ manual ])
        expect(checked_values("outcome[source_version_ids][]")).to match_array(versions.map(&:to_s))
        expect(checked_values("outcome[additional_category_ids][]")).to include(extra.id.to_s)
        expect(record.reload.outcome_entry).to be_nil

        2.times { complete(fields) }
        expect(response).to have_http_status(:see_other)
        expect(record.record_entries.where(kind: "outcome").sole.published_version.body).to eq(manual)
        expect(OutcomeSource.count).to be_zero
        expect(adapter).to have_received(:call).once
      end
    end

    it "手入力が空でも、エラー後に選んだ原文を署名付きで確定できる" do
      fields = outcome_input.merge(body: "")
      allow(adapter).to receive(:call).and_raise(TextPolisher::Timeout)
      preview_outcome(fields)
      expect(response).to have_http_status(:unprocessable_content)
      preview_outcome(fields.merge(use_sources: "1"))
      originals = textarea_values("outcome[proposed_texts][]")
      expect(originals).to eq([ reply_body, memo_body ])
      expect(record.reload.outcome_entry).to be_nil
      adopted = fields.merge(adopt: "1", preview_token: value("outcome[preview_token]"), proposed_texts: originals)
      2.times { complete(adopted) }
      entry = record.reload.outcome_entry
      expect(entry.published_version.body).to include(reply_body, memo_body)
      expect(entry.outcome_sources.pluck(:source_version_id, :adopted_text)).to eq(versions.zip(originals))
      expect(adapter).to have_received(:call).once
    end

    it "訂正済みの発言を選ぶと当時の訂正者名・版が残り、相談の取り下げ時に発言元も消える" do
      colleague.user.update!(display_name: "ミナ（設備担当）")
      reply.correct_body!(member: colleague, body: "担当者へ交換を依頼中です。", base_version: 1)
      current = reply.reload.latest_version
      fields = outcome_input.merge(source_version_ids: [ current.id ])
      preview_outcome(fields.merge(use_sources: "1"))
      adopted = fields.merge(adopt: "1", preview_token: value("outcome[preview_token]"),
                             proposed_texts: [ current.body ])
      complete(adopted)
      source = record.reload.outcome_entry.outcome_sources.sole
      expect(source).to have_attributes(source_version: current, speaker_name: "ミナ（設備担当）", adopted_text: current.body)
      get team_record_path(team, record)
      expect(page.at_css("section.record-outcome-sources").text).to include("第2版", "ミナ（設備担当）")
      path = team_record_withdrawal_path(team, record)
      get path
      delete path, params: { confirmation: value("confirmation") }
      expect(response).to have_http_status(:see_other)
      expect(OutcomeSource.exists?(source.id)).to be(false)
    end

    it "掲載案を見ている間に返信が訂正されたら古い版のまま完結しない" do
      fields = outcome_input
      allow(adapter).to receive(:call).and_return(proposals)
      preview_outcome(fields)
      adopted = fields.merge(adopt: "1", preview_token: value("outcome[preview_token]"), proposed_texts: proposals)
      reply.correct_body!(member: colleague, body: "メーカーから回答がありました。", base_version: 1)
      complete(adopted)
      expect(response).to have_http_status(:conflict)
      expect(record.reload).to have_attributes(status: "open", outcome_entry: nil)
      expect(OutcomeSource.count).to be_zero
    end

    it "別の画面で既に原文を確定していたら、後から送った掲載案を競合画面から読み返せる" do
      fields = outcome_input
      allow(adapter).to receive(:call).and_return(proposals)
      preview_outcome(fields)
      edited = [ "メーカーへ依頼するという提案です。", "購入店からの返事待ちです。" ]
      adopted = fields.merge(adopt: "1", preview_token: value("outcome[preview_token]"), proposed_texts: edited)
      complete(fields)
      expect(response).to have_http_status(:see_other)
      complete(adopted)
      expect(response).to have_http_status(:conflict)
      expect(page.text).to include("今回編集した掲載文", *edited)
      expect(record.reload.outcome_entry.published_version.body).to eq(manual)
      expect(OutcomeSource.count).to be_zero
    end

    it "別の相談や別チームの版、相談の原文を直接指定しても生成しない" do
      other = consultation(owner)
      outsider = join(Team.create!(name: "別チーム"), "アキ")
      foreign = consultation(outsider)
      forbidden = [ publish(other, owner, "progress", "他の相談のメモ"),
                    publish(foreign, outsider, "reply", "別チームの返信"), record.original_entry ]
      fields = outcome_input
      forbidden.each do |entry|
        preview_outcome(fields.merge(source_version_ids: [ versions.first, entry.latest_version.id ]))
        expect(response).to have_http_status(:unprocessable_content)
      end
      expect(adapter).not_to have_received(:call)
      expect(record.reload.outcome_entry).to be_nil
    end

    it "同じチームでも本人以外はプレビューも、本人の採用情報による確定もできない" do
      fields = outcome_input
      allow(adapter).to receive(:call).and_return(proposals)
      preview_outcome(fields)
      adopted = fields.merge(adopt: "1", preview_token: value("outcome[preview_token]"), proposed_texts: proposals)
      delete session_path
      log_in(colleague)
      preview_outcome(fields)
      expect(response).to have_http_status(:not_found)
      complete(adopted)
      expect(response).to have_http_status(:not_found)
      expect(record.reload.outcome_entry).to be_nil
      expect(adapter).to have_received(:call).once
    end

    def add_unselected_material
      publish(record, colleague, "reply", "未選択の返信です。")
      Draft.progress_for(record, owner).update!(body: "未共有のメモです。")
      image = Rails.root.join("spec/fixtures/files/portrait_equipment.png")
      Photo.store!(record, Rack::Test::UploadedFile.new(image, "image/png"))
    end

    def consultation(member)
      ConsultationForm.new(category_id: category.id, title: "架空の設備相談", body: "相談の原文",
                           submission_key: SecureRandom.uuid).save!(member)
    end

    def publish(target, member, kind, body)
      RecordEntry.publish!(record: target, membership: member, kind: kind, body: body)
    end

    def outcome_input
      get new_team_record_outcome_path(team, record)
      expect(checked_values("outcome[source_version_ids][]")).to be_empty
      { body: manual, source_version_ids: versions, reply_review: value("outcome[reply_review]"),
        additional_category_ids: [ extra.id ] }
    end

    def preview_outcome(fields)
      post preview_team_record_outcome_path(team, record), params: { outcome: fields }
    end

    def complete(fields)
      post team_record_outcome_path(team, record), params: { outcome: fields }
    end
  end

  context "直接共有" do
    let(:proposal) { "購入店に問い合わせ、交換窓口が分かりました。交換はまだです。" }
    let(:edited) { "購入店に交換窓口を教わりました。部品はまだ交換していません。" }

    it "本人の本文だけを送り、掲載案を編集して確定した場合も元の入力と署名を保持する" do
      fields = share_input
      expect(adapter).not_to have_received(:call)
      allow(adapter).to receive(:call).with(texts: [ manual ]).and_return([ proposal ])
      expect { preview_share(fields) }.not_to change(Record, :count)
      expect(textarea_values("proposal_body")).to eq([ proposal ])
      expect(page.text).to include(manual, owner.user.display_name)
      token = value("source_token")
      confirm_share(fields, use_proposal: "1", proposal_body: edited, source_token: token)
      expect(page.text).to include(edited)
      expect(team.records).to be_empty
      evidence = value("confirmation")
      2.times { publish_share(evidence) }
      record = team.records.sole
      expect(record.original_entry.published_version.body).to eq(manual)
      expect(record.outcome_entry.published_version.body).to eq(edited)
      get team_record_path(team, record)
      source = page.at_css("section.record-outcome-sources li")
      expect(source.text).to include("直接共有の原文", owner.user.display_name, manual, "第1版")
      expect(adapter).to have_received(:call).once
    end

    adapter_failures.each do |failure, public_error|
      it "#{failure.name.demodulize}でも原文、表題、カテゴリが残り、本人が確認してから原文1件を公開する" do
        fields = share_input
        allow(adapter).to receive(:call).and_raise(failure.new("テスト用の内部通信情報"))
        preview_share(fields)
        expect(response).to have_http_status(:unprocessable_content)
        expect(page.at_css("[role=alert]").text.strip).to eq(public_error.new.message)
        expect(textarea_values("direct_share[body]")).to eq([ manual ])
        expect(value("direct_share[title]")).to eq(fields[:title])
        expect(checked_values("direct_share[additional_category_ids][]")).to include(extra.id.to_s)
        expect(value("direct_share[submission_key]")).to eq(fields[:submission_key])
        expect(team.records).to be_empty

        confirm_share(fields)
        token = value("confirmation")
        2.times { publish_share(token) }
        expect(team.records.sole.outcome_entry.published_version.body).to eq(manual)
        expect(OutcomeSource.count).to be_zero
        expect(adapter).to have_received(:call).once
      end
    end

    it "他の所属や別の投稿に採用情報を転用しても共有用の確認情報を受け取れない" do
      fields = share_input
      allow(adapter).to receive(:call).and_return([ proposal ])
      preview_share(fields)
      adoption = { use_proposal: "1", proposal_body: edited, source_token: value("source_token") }
      confirm_share(share_input, **adoption)
      expect(page.at_css("input[name=confirmation]")).to be_nil
      delete session_path
      log_in(colleague)
      confirm_share(fields, **adoption)
      expect(page.at_css("input[name=confirmation]")).to be_nil
      expect(team.records).to be_empty
      expect(adapter).to have_received(:call).once
    end

    def share_input
      get share_team_records_path(team)
      { category_id: category.id, additional_category_ids: [ extra.id ], title: "交換窓口の案内",
        body: manual, submission_key: value("direct_share[submission_key]") }
    end

    def preview_share(fields)
      post polish_share_team_records_path(team), params: { direct_share: fields }
    end

    def confirm_share(fields, **adoption)
      post confirm_share_team_records_path(team), params: { direct_share: fields, **adoption }
    end

    def publish_share(token)
      post publish_share_team_records_path(team), params: { confirmation: token }
    end
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def value(name)
    page.at_css("input[name='#{name}']")["value"]
  end

  def textarea_values(name)
    page.css("textarea[name='#{name}']").map { |e| e.text.strip }
  end

  def checked_values(name)
    page.css("input[name='#{name}'][checked]").map { |e| e["value"] }
  end

  def join(group, name)
    user = create(:user, display_name: name, email_verified_at: Time.current, password: "testing-text-polishing")
    group.memberships.create!(user: user, role: "member", joined_at: 1.day.ago, welcome_seen_at: Time.current)
  end

  def log_in(member)
    post session_path, params: { email: member.user.email, password: "testing-text-polishing" }
    expect(response).to redirect_to(account_path)
  end
end
