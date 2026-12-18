require "rails_helper"
require "net/http"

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
    let(:source_kinds) { %w[reply progress] }
    let!(:reply) { publish(record, colleague, "reply", "メーカーに交換を依頼してみてはどうでしょう。確認できたら共有してください。") }
    let!(:memo) { publish(record, owner, "progress", "購入店に電話して窓口からの回答を待っています。") }
    let(:reply_body) { reply.latest_version.body }
    let(:memo_body) { memo.latest_version.body }
    let(:versions) { [ reply.latest_version.id, memo.latest_version.id ] }
    let(:proposals) { [ reply_body.sub("。", "。\n"), memo_body.sub("電話して", "電話して、") ] }

    after { record.photo&.image&.purge }

    it "選択した版を一度だけ整え、AI要約の採用・再送後も当時の本文と発言者を読める" do
      add_unselected_material
      fields = outcome_input
      expect(adapter).not_to have_received(:call)
      allow(adapter).to receive(:call).with(texts: [ reply_body, memo_body ]).and_return(proposals)
      expect { preview_outcome(fields) }.not_to change(OutcomeSource, :count)
      expect(adapter).to have_received(:call).with(texts: [ reply_body, memo_body ]).once
      expect(page.text).to include(owner.user.display_name, colleague.user.display_name)
      expect(page.text).not_to include("掲載文を編集する")
      expect(textarea_values("outcome[proposed_texts][]")).to eq(proposals)
      inline_reply = reply_body.sub("。", "。 ")
      expected = "【現状】\nユイさんの対応メモによると、#{proposals.last}\n\n【補足】\nミナさんによると、#{inline_reply}"
      expect_single_preview(expected)
      expect(record.reload.status).to eq("open")

      adopted = fields.merge(adopt: "1", preview_token: value("outcome[preview_token]"), proposed_texts: proposals)
      2.times { complete(adopted) }
      expect(response).to have_http_status(:see_other)
      expect(record.reload.outcome_entry.published_version.body).to eq(expected)
      expect(OutcomeSource.order(:position).pluck(:source_version_id, :adopted_text)).to eq(versions.zip(proposals))

      reply.correct_body!(member: colleague, body: "現在の返信内容です。", base_version: 1)
      colleague.user.update!(display_name: "新しい表示名")
      get team_record_path(team, record)
      source_items = page.css("section.record-outcome-sources li")
      expect(source_items.size).to eq(2)
      expect(source_items.first.text).to include("ミナ", "仲間の返信", "第1版", reply_body, proposals.first)
      expect(source_items.last.text).to include("ユイ", "対応メモ", "第1版", memo_body, proposals.last)
      expect(page.css(".record-text-heading")).to be_empty
    end

    context "発言者を先に示す掲載案" do
      let(:reply) { publish(record, colleague, "reply", "メーカーに交換を依頼してみてはどうでしょう。") }
      let(:memo) { publish(record, owner, "progress", "購入店からの回答を待っています。") }

      it "訂正した返信と対応メモの書き直しを発言ごとに確認し、採用後も原文・版・発言者を保つ" do
        originals = [ "受付でケーブルを確認した。", "購入店に問い合わせたら、交換窓口が分かった。" ]
        reply.correct_body!(member: colleague, body: originals.first, base_version: 1)
        progress = publish(record, owner, "progress", originals.last)
        selected = [ reply.reload.latest_version.id, progress.latest_version.id ]
        fields = outcome_input.merge(source_version_ids: selected.reverse)
        rewrites = [ [ "受付でケーブルを確認しました。" ], [ "購入店に問い合わせたところ、交換窓口が分かりました。" ] ]
        items = classification_items([ [ %w[tried] ], [ %w[tried found] ] ], rewrites: rewrites)
        stub_openai_response(originals, items)

        expect { preview_outcome(fields) }.not_to change(OutcomeSource, :count)
        expect(response).to have_http_status(:ok)
        texts = textarea_values("outcome[proposed_texts][]")
        expect(texts).to eq(rewrites.flatten)
        expected = "【結果】\nユイさんの対応メモによると、#{texts.last}\n\n【補足】\nミナさんによると、#{texts.first}"
        expect_single_preview(expected)
        expect(page.text).to include(*originals)
        complete(fields.merge(adopt: "1", preview_token: value("outcome[preview_token]"), proposed_texts: texts))
        expect(response).to have_http_status(:see_other)

        outcome = record.reload.outcome_entry
        expect(outcome.published_version.body).to eq(expected)
        sources = outcome.outcome_sources.order(:position)
        expect(sources.pluck(:source_version_id, :speaker_name, :adopted_text)).to eq(selected.zip(%w[ミナ ユイ], texts))
        saved_versions = sources.map(&:source_version)
        expect(saved_versions.map(&:body)).to eq(originals)
        expect(saved_versions.map(&:version_no)).to eq([ 2, 1 ])
      end

      it "回答待ちを現状とし、確認後に別の見出しを挿入しても確定させない" do
        add_unselected_material
        fields = outcome_input.merge(source_version_ids: versions.reverse)
        stub_openai_response([ reply_body, memo_body ], classification_items([ [ %w[advice] ], [ %w[status] ] ]))

        preview_outcome(fields)
        expect(response).to have_http_status(:ok)
        expect(textarea_values("outcome[proposed_texts][]")).to eq([ reply_body, memo_body ])
        expected = "【現状】\nユイさんの対応メモによると、#{memo_body}\n\n【補足】\nミナさんから「#{reply_body}」との提案がありました。"
        expect_single_preview(expected)
        expect(page.text).to include("ミナ", "ユイ", reply_body, memo_body)
        changed = [ "■ 提案・助言\n#{reply_body}", "■ 現在の状況\n#{memo_body}" ]
        adopted = fields.merge(adopt: "1", preview_token: value("outcome[preview_token]"), proposed_texts: changed)
        complete(adopted)
        expect(response).to have_http_status(:unprocessable_content)
        expect(record.reload).to have_attributes(status: "open", outcome_entry: nil)
        expect(OutcomeSource.count).to be_zero
      end

      context "原文に投稿者が記した見出しがある場合" do
        let(:reply) { publish(record, colleague, "reply", "■ 提案・助言\nメーカーに交換を依頼してみてはどうでしょう。") }
        let(:memo) { publish(record, owner, "progress", "■ 現在の状況\n購入店からの返答を待っています。") }

        it "採用元の見出しと改行は保持し、掲載時は発言者を添える" do
          fields = outcome_input.merge(source_version_ids: versions.reverse)
          texts = [ reply_body, memo_body ]
          stub_openai_response(texts, classification_items([ [ %w[advice] ], [ %w[status] ] ]))
          preview_outcome(fields)
          expect(response).to have_http_status(:ok)
          expected = "【現状】\nユイさんの対応メモによると、■ 現在の状況 購入店からの返答を待っています。\n\n【補足】\n" \
                     "ミナさんから「■ 提案・助言 メーカーに交換を依頼してみてはどうでしょう。」との提案がありました。"
          expect_single_preview(expected)
          adopted = fields.merge(adopt: "1", preview_token: value("outcome[preview_token]"), proposed_texts: texts)
          2.times { complete(adopted) }
          expect(response).to have_http_status(:see_other)

          entry = record.reload.outcome_entry
          expect(entry.published_version.body).to eq(expected)
          expect(entry.outcome_sources.order(:position).pluck(:source_version_id, :speaker_name, :adopted_text))
            .to eq(versions.zip(%w[ミナ ユイ], texts))
          get team_record_path(team, record)
          source_items = page.css("section.record-outcome-sources li")
          headings = source_items.css(".record-text-heading").map { |heading| heading.text.chomp }
          expect(headings).to eq([ "■ 提案・助言", "■ 現在の状況" ])
          expect(source_items.first.text).to include("ミナ", reply_body, "第1版")
          expect(source_items.last.text).to include("ユイ", memo_body, "第1版")
        end
      end

      it "提案を実施済みと誤分類した発言だけを原文に戻し、安全な書き直しを採用する" do
        fields = outcome_input
        rewrites = [ [ "メーカーに交換を依頼しました。" ], [ "購入店からの回答を待っている。" ] ]
        items = classification_items([ [ %w[tried] ], [ %w[status] ] ], rewrites: rewrites)
        stub_openai_response([ reply_body, memo_body ], items)

        preview_outcome(fields)
        expect(response).to have_http_status(:ok)
        texts = [ reply_body, rewrites.last.first ]
        expect(textarea_values("outcome[proposed_texts][]")).to eq(texts)
        expected = "【現状】\nユイさんの対応メモによると、#{texts.last}\n\n【補足】\nミナさんから「#{texts.first}」との提案がありました。"
        expect_single_preview(expected)
        complete(fields.merge(adopt: "1", preview_token: value("outcome[preview_token]"), proposed_texts: texts))
        expect(response).to have_http_status(:see_other)
        expect(record.reload.outcome_entry.outcome_sources.order(:position).pluck(:adopted_text)).to eq(texts)
      end

      context "対応メモが2件ある場合" do
        let(:source_kinds) { %w[progress progress] }

        it "前の対応メモに解決と書いてあっても最新の回答待ちを先に示す" do
          earlier = publish(record, owner, "progress", "一度復旧しました。")
          recent = publish(record, owner, "progress", "再発し、返事を待っています。")
          ids = [ earlier.latest_version.id, recent.latest_version.id ]
          texts = [ earlier.latest_version.body, recent.latest_version.body ]
          stub_openai_response(texts, classification_items([ [ %w[found] ], [ %w[status] ] ]))
          preview_outcome(outcome_input.merge(source_version_ids: ids.reverse))
          expect_single_preview(
            "【現状】\nユイさんの対応メモによると、#{texts.last}\n\n【補足】\nユイさんの以前の対応メモによると、#{texts.first}"
          )
        end
      end

      context "前回の復旧と今回の経過" do
        let(:parts) do
          [
            [ "前回はルーターの再起動で復旧しました。" ],
            [ "今回は回線会社に確認してみてはどうでしょう？" ],
            [ "回線会社に問い合わせました。", "今は返事を待っています。" ]
          ]
        end
        let(:unselected) { "月曜の当番表を確認します。" }
        let(:source_kinds) { %w[reply reply progress] }
        let!(:selected_ids) do
          members = [ join(team, "仲間A"), join(team, "仲間B"), owner ]
          entries = members.zip(%w[reply reply progress], parts.map(&:join)).map do |member, kind, body|
            publish(record, member, kind, body)
          end
          publish(record, colleague, "reply", unselected)
          entries.map { |entry| entry.latest_version.id }
        end

        it "今回の状況を先頭に過去の復旧と助言を続け、採用元は発言順に保持する" do
          fields = outcome_input.merge(source_version_ids: selected_ids.reverse)
          classifications = classification_items([ [ %w[status] ], [ %w[tried advice] ], [ %w[tried], %w[status] ] ])
          stub_openai_response(parts.map(&:join), classifications, expected_parts: parts)

          preview_outcome(fields)
          expect(response).to have_http_status(:ok)
          texts = parts.map(&:join)
          expected = "【現状】\nユイさんの対応メモによると、#{texts.last}\n\n【補足】\n仲間Aさんによると、#{texts.first}\n\n" \
                     "仲間Bさんから「#{texts.second}」との提案がありました。"
          expect_single_preview(expected)
          signatures = [ "仲間A（仲間の返信） · 第1版", "仲間B（仲間の返信） · 第1版", "ユイ（対応メモ） · 第1版" ]
          expect(textarea_values("outcome[proposed_texts][]")).to eq(texts)
          sources = page.css("details textarea[name='outcome[proposed_texts][]'][readonly]")
          expect(sources.map { |field| field.parent.at_css("h3").text.squish }).to eq(signatures)
          complete(fields.merge(adopt: "1", preview_token: value("outcome[preview_token]"), proposed_texts: texts))
          expect(response).to have_http_status(:see_other)

          outcome = record.reload.outcome_entry
          expect(outcome.published_version.body).to eq(expected)
          expect(outcome.outcome_sources.order(:position).pluck(:source_version_id, :speaker_name, :adopted_text))
            .to eq(selected_ids.zip(%w[仲間A 仲間B ユイ], texts))
          get team_record_path(team, record)
          details = page.at_css("section.record-outcome-sources")
          source_signatures = details.css("li").map { |item| item.at_css(".record-entry-meta").text.squish }
          expect(source_signatures).to eq([ "仲間の返信 · 仲間A · 第1版", "仲間の返信 · 仲間B · 第1版", "対応メモ · ユイ · 第1版" ])
          expect(details.text).not_to include(unselected)
        end
      end
    end

    shared_examples "不正な固定応答から原文で完結" do
      it "掲載案を破棄し、再送しても選んだ原文だけを保存できる" do
        fields = outcome_input.merge(body: "")
        stub_openai_response([ reply_body, memo_body ], fixed_items)
        preview_outcome(fields)
        expect(response).to have_http_status(:unprocessable_content)
        expect(page.at_css("[role=alert]").text.strip).to eq(TextPolisher::Error::MESSAGE)
        expect(page.text).not_to include("■ 試したこと", "■ 現在の状況", "受け取った。")
        expect(page.css("textarea[name='outcome[proposed_texts][]'], button[name='outcome[adopt]']")).to be_empty
        expect(page.at_css("input[name='outcome[preview_token]']")).to be_nil
        expect(checked_values("outcome[source_version_ids][]")).to match_array(versions.map(&:to_s))
        expect(record.reload.outcome_entry).to be_nil

        preview_outcome(fields.merge(use_sources: "1"))
        originals = textarea_values("outcome[proposed_texts][]")
        expect(originals).to eq([ reply_body, memo_body ])
        adopted = fields.merge(adopt: "1", preview_token: value("outcome[preview_token]"), proposed_texts: originals)
        2.times { complete(adopted) }
        expect(response).to have_http_status(:see_other)
        saved_sources = record.reload.outcome_entry.outcome_sources.order(:position)
        expect(saved_sources.pluck(:source_version_id, :speaker_name, :adopted_text))
          .to eq(versions.zip(%w[ミナ ユイ], originals))
      end
    end

    context "不正な固定応答" do
      let(:valid_items) { classification_items([ [ %w[advice], %w[advice] ], [ %w[tried status] ] ]) }

      context "発言が欠けた場合" do
        let(:fixed_items) { valid_items.take(1) }

        include_examples "不正な固定応答から原文で完結"
      end

      context "発言番号ごと逆順になった場合" do
        let(:fixed_items) { valid_items.reverse }

        include_examples "不正な固定応答から原文で完結"
      end

      context "未送信の発言番号を返した場合" do
        let(:fixed_items) { [ valid_items.first, valid_items.last.merge(source_index: 9) ] }

        include_examples "不正な固定応答から原文で完結"
      end

      context "発言番号を保ったまま本文が入れ替わった場合" do
        let(:fixed_items) { [ valid_items.first.merge(text: memo_body), valid_items.last.merge(text: reply_body) ] }

        include_examples "不正な固定応答から原文で完結"
      end

      context "一部の発言だけが不正な場合" do
        let(:fixed_items) { [ valid_items.first, valid_items.last.merge(text: "窓口から回答を受け取った。") ] }

        include_examples "不正な固定応答から原文で完結"
      end

      context "発言内の一部が欠けた場合" do
        let(:fixed_items) { [ valid_items.first.merge(parts: valid_items.first[:parts].take(1)), valid_items.last ] }

        include_examples "不正な固定応答から原文で完結"
      end

      context "発言内で同じ番号を繰り返した場合" do
        let(:fixed_items) do
          repeated = valid_items.first.fetch(:parts).first
          [ valid_items.first.merge(parts: [ repeated, repeated ]), valid_items.last ]
        end

        include_examples "不正な固定応答から原文で完結"
      end

      context "発言内の番号を入れ替えた場合" do
        let(:fixed_items) { [ valid_items.first.merge(parts: valid_items.first[:parts].reverse), valid_items.last ] }

        include_examples "不正な固定応答から原文で完結"
      end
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
      adopted = fields.merge(adopt: "1", preview_token: value("outcome[preview_token]"), proposed_texts: proposals)
      complete(fields)
      expect(response).to have_http_status(:see_other)
      complete(adopted)
      expect(response).to have_http_status(:conflict)
      expected = "【現状】\nユイさんの対応メモによると、#{proposals.last}\n\n【補足】\nミナさんによると、#{proposals.first.tr("\n", " ")}"
      expect(page.text).to include("直前のAI要約", expected)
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

    def expected_input(items)
      sources = items.zip(source_kinds).map { |item, kind| item.merge(kind: kind) }
      { consultation: "相談の原文", sources: sources }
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
    let(:proposal) { manual.sub("問い合わせて", "問い合わせて、") }
    let(:edited) { "購入店に交換窓口を教わりました。部品はまだ交換していません。" }

    it "AIが整えた文章と変更不要な文を並べ、本人が採用するまで保存せず原文も残す" do
      parts = [ "購入店に問い合わせたら、交換窓口が分かった。", "窓口からの回答を待っています。" ]
      fields = share_input.merge(body: parts.join)
      rewrite = "購入店に問い合わせたところ、交換窓口が分かりました。"
      items = classification_items([ [ %w[tried found], %w[status] ] ], rewrites: [ [ rewrite, "" ] ])
      stub_openai_response([ parts.join ], items, expected_parts: [ parts ])

      preview_share(fields)
      expect(response).to have_http_status(:ok)
      expect(page.at_css(".consultation-body").text).to eq(parts.join)
      proposal = textarea_values("proposal_body").sole
      expect(proposal).to eq(rewrite + parts.last)
      confirm_share(fields, use_proposal: "1", proposal_body: proposal, source_token: value("source_token"))
      expect(team.records).to be_empty
      publish_share(value("confirmation"))
      expect(response).to have_http_status(:see_other)

      record = team.records.sole
      original = record.original_entry.published_version
      expect(original).to have_attributes(body: parts.join, version_no: 1)
      expect(record.outcome_entry.published_version.body).to eq(proposal)
      expect(record.outcome_entry.outcome_sources.sole).to have_attributes(source_version: original, speaker_name: "ユイ")
    end

    it "Responses APIの固定応答で交換状況が未記載のまま共有できる" do
      source = "購入店に問い合わせて交換窓口が分かった"
      proposed = "購入店に問い合わせて交換窓口が分かりました。"
      fields = share_input.merge(body: source)
      items = classification_items([ [ %w[tried found] ] ], rewrites: [ [ proposed ] ])
      stub_openai_response([ source ], items)

      preview_share(fields)
      expect(response).to have_http_status(:ok)
      expect(textarea_values("proposal_body")).to eq([ proposed ])
      confirm_share(fields, use_proposal: "1", proposal_body: proposed, source_token: value("source_token"))
      publish_share(value("confirmation"))

      record = team.records.sole
      expect(record.original_entry.published_version.body).to eq(source)
      expect(record.outcome_entry.published_version.body).to eq(proposed)
      get team_record_path(team, record)
      expect(page.css(".record-text-heading")).to be_empty
      expect(page.at_css("section.record-outcome-sources").text).to include("ユイ", "第1版", source)
      expect(page.text).not_to include("■ 現在の状況", "■ 提案・助言")
    end

    it "対象本文を文単位で送り、3つの分類を見出しにせず原文順でつなぐ" do
      parts = %w[購入店に問い合わせました。 交換窓口が分かりました。 部品はまだ交換していません。]
      fields = share_input.merge(body: parts.join)
      classified = classification_items([ [ %w[tried], %w[found], %w[status] ] ])
      stub_openai_response([ parts.join ], classified, expected_parts: [ parts ])

      preview_share(fields)
      expect(response).to have_http_status(:ok)
      expect(textarea_values("proposal_body")).to eq([ parts.join ])
      expect(page.text).not_to include("■")
      expect(team.records).to be_empty
    end

    it "同じ発言内で推測を断定した文だけを原文に戻し、採用後も原文と掲載文の対応を読める" do
      parts = %w[扉を点検したが改善しなかった。 接点が原因っぽい。 今は使えています。]
      body = parts.join
      rewrites = [ "扉を点検しましたが改善しませんでした。", "接点が原因です。", "今は使えている。" ]
      expected = rewrites.first + parts.second + rewrites.last
      fields = share_input.merge(body: body)
      labels = classification_items([ [ %w[tried found], %w[found], %w[status] ] ], rewrites: [ rewrites ])
      stub_openai_response([ body ], labels, expected_parts: [ parts ])

      preview_share(fields)
      expect(response).to have_http_status(:ok)
      expect(textarea_values("proposal_body")).to eq([ expected ])
      confirm_share(fields, use_proposal: "1", proposal_body: expected, source_token: value("source_token"))
      token = value("confirmation")
      2.times { publish_share(token) }

      record = team.records.sole
      expect(record.outcome_entry.published_version.body).to eq(expected)
      get team_record_path(team, record)
      expect(page.css(".record-text-heading")).to be_empty
      source = page.at_css("section.record-outcome-sources li")
      expect(source.text).to include("ユイ", "第1版", body)
    end

    {
      "予約表の変更と見え方" => [
        [ "予約表の表示を週単位に切り替えました。", "空き枠が一目で見えるようになりました。" ],
        [ %w[tried], %w[found] ],
        [ "", "" ]
      ],
      "引用された依頼と未実施の状況" => [
        [ "担当者から『端末を再起動してみてください』と言われました。", "まだ再起動していません。" ],
        [ %w[tried], %w[status] ],
        [ "担当者が端末を再起動しました。", "再起動しました。" ]
      ],
      "ケーブルを替えた結果と原因の推測" => [
        [ "予備のケーブルに替えました。", "画面が映りました。", "もとのケーブルが原因かもしれません。", "今は使えています。" ],
        [ %w[tried], %w[found], %w[found], %w[status] ],
        [ "", "", "もとのケーブルが原因です。", "" ]
      ]
    }.each do |scenario, (parts, classifications, rewrites)|
      it "#{scenario}を原文どおりの順で確認して採用できる" do
        body = parts.join
        fields = share_input.merge(body: body)
        items = classification_items([ classifications ], rewrites: [ rewrites ])
        stub_openai_response([ body ], items, expected_parts: [ parts ])

        preview_share(fields)
        expect(response).to have_http_status(:ok)
        expect(textarea_values("proposal_body")).to eq([ body ])
        confirm_share(fields, use_proposal: "1", proposal_body: body, source_token: value("source_token"))
        publish_share(value("confirmation"))
        expect(response).to have_http_status(:see_other)

        record = team.records.sole
        expect(record.outcome_entry.published_version.body).to eq(body)
        get team_record_path(team, record)
        detail = page.css("section.record-section").find { |section| section.at_css("h2")&.text == "対応結果" }
        expect(detail.at_css(".consultation-body").text).to eq(body)
        expect(detail.css(".record-text-heading")).to be_empty
        source = page.at_css("section.record-outcome-sources li")
        expect(source.at_css(".consultation-body").text).to eq(body)
        expect(source.at_css(".record-entry-meta").text.squish).to eq("直接共有の原文 · ユイ · 第1版")
      end
    end

    {
      "提案を試したことに分類" => [ "交換を依頼してはどうか？", %w[tried], "交換を依頼した。" ],
      "回答待ちを分かったことに分類" => [ "回答を待っています。", %w[found], "回答が届きました。" ],
      "未交換を試したことに分類" => [ "部品は未交換です。", %w[tried], "部品を交換しました。" ]
    }.each do |scenario, (source, labels, rewrite)|
      it "#{scenario}したら追加通信なしで原文に戻し、そのまま保存できる" do
        fields = share_input.merge(body: source)
        stub_openai_response([ source ], classification_items([ [ labels ] ], rewrites: [ [ rewrite ] ]))

        preview_share(fields)
        expect(response).to have_http_status(:ok)
        expect(textarea_values("proposal_body")).to eq([ source ])
        expect(page.text).not_to include("■")
        confirm_share(fields, use_proposal: "1", proposal_body: source, source_token: value("source_token"))
        token = value("confirmation")
        2.times { publish_share(token) }
        expect(response).to have_http_status(:see_other)
        expect(team.records.sole.outcome_entry.published_version.body).to eq(source)
      end
    end

    {
      "未交換を交換済みに変更" => [ "部品は未交換です。", "部品は交換済みです。" ],
      "窓口判明を交換完了に変更" => [ "交換窓口が分かった。", "交換が完了した。" ],
      "提案を依頼済みに変更" => [ "交換を依頼してはどうか？", "交換を依頼した。" ],
      "回答待ちを受領済みに変更" => [ "回答を待っています。", "回答を受け取りました。" ],
      "語の途中に句読点を追加" => [ "部品は未交換です。", "部品は未。交換です。" ]
    }.each do |scenario, (source, proposed)|
      it "固定応答が#{scenario}したら掲載案を出さず、再送しても原文1件を共有する" do
        fields = share_input.merge(body: source)
        part = { part_index: 0, headings: %w[status], rewrite: "", ambiguities: [], candidates: [], text: proposed }
        invented = [ { source_index: 0, parts: [ part ] } ]
        stub_openai_response([ source ], invented)

        preview_share(fields)
        expect(response).to have_http_status(:unprocessable_content)
        expect(page.at_css("[role=alert]").text.strip).to eq(TextPolisher::Error::MESSAGE)
        expect(page.text).not_to include(proposed)
        expect(page.css("textarea[name='proposal_body'], button[name='use_proposal']")).to be_empty
        expect(page.at_css("input[name='source_token']")).to be_nil
        expect(textarea_values("direct_share[body]")).to eq([ source ])
        expect(team.records).to be_empty

        confirm_share(fields)
        token = value("confirmation")
        2.times { publish_share(token) }
        expect(response).to have_http_status(:see_other)
        expect(team.records.sole.outcome_entry.published_version.body).to eq(source)
      end
    end

    { "未有効" => { enabled: nil }, "キーなし" => { key: nil } }.each do |setting, options|
      it "#{setting}ならResponses APIに接続せず原文を保存できる" do
        use_openai_adapter(**options)
        expect(Net::HTTP).not_to receive(:new)
        fields = share_input

        preview_share(fields)
        expect(response).to have_http_status(:unprocessable_content)
        expect(page.at_css("[role=alert]").text.strip).to eq(TextPolisher::Unavailable::MESSAGE)
        expect(textarea_values("direct_share[body]")).to eq([ manual ])
        confirm_share(fields)
        publish_share(value("confirmation"))
        expect(team.records.sole.outcome_entry.published_version.body).to eq(manual)
      end
    end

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

    def expected_input(items)
      items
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

  def use_openai_adapter(enabled: "1", key: "testing-responses-api")
    allow(TextPolisher).to receive(:adapter).and_call_original
    allow(Rails.env).to receive(:development?).and_return(true)
    settings = { "TEXT_POLISHER_OPENAI_ENABLED" => enabled, "OPENAI_API_KEY" => key }
    allow(ENV).to receive(:[]).and_wrap_original do |read, name|
      settings.fetch(name) { read.call(name) }
    end
  end

  def stub_openai_response(sources, items, expected_parts: nil)
    use_openai_adapter
    http = Net::HTTP.new("api.openai.com", 443, nil)
    expect(Net::HTTP).to receive(:new).with("api.openai.com", 443, nil).and_return(http)
    request = openai_request_for(sources, expected_parts)
    expect(http).to receive(:request).with(request).once.and_return(openai_reply(items))
  end

  def openai_request_for(sources, expected_parts)
    items = expected_parts ? wire_items(expected_parts, :text) : TextPolisher::SectionPlan.sources(sources)
    expected = expected_input(items).as_json
    satisfy("send only the expected texts and source metadata to /v1/responses") do |request|
      input = JSON.parse(request.body).fetch("input")
      request.path == "/v1/responses" && JSON.parse(input) == expected
    end
  end

  def openai_reply(items)
    response = Net::HTTPOK.new("1.1", "200", "OK")
    content = { type: "output_text", text: { items: items }.to_json }
    payload = { status: "completed", output: [ { type: "message", role: "assistant", content: [ content ] } ] }
    allow(response).to receive(:body).and_return(payload.to_json)
    response
  end

  def classification_items(sources, rewrites: nil)
    wire_items(sources, :headings).each_with_index do |item, index|
      item.fetch(:parts).each_with_index do |part, position|
        part[:rewrite] = rewrites ? rewrites.fetch(index).fetch(position) : ""
        part[:ambiguities] = []
        part[:candidates] = []
      end
    end
  end

  def expect_single_preview(text)
    proposal = page.at_css("#outcome-proposal")
    expect(proposal.text).to include("AIによる要約")
    paragraphs = proposal.css(".completion-preview > p")
    expect(paragraphs.map { |paragraph| paragraph.text.strip }).to eq([ text ])
  end

  def wire_items(sources, part_key)
    sources.map.with_index do |parts, source_index|
      items = parts.map.with_index { |value, part_index| { part_index: part_index, part_key => value } }
      { source_index: source_index, parts: items }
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
