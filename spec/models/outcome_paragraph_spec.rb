require "rails_helper"

RSpec.describe OutcomeParagraph do
  describe ".compose" do
    it "結果と補足を分け、補足は最初に発言した順に表示する" do
      lead = [ "時計が動いた。", "ユイ", "progress" ]
      replies = [
        [ "昨日も同じ症状でした。", "B" ], [ "予備があります。", "C" ],
        [ "交換しますか？", "D" ], [ "まだ交換していません。", "E" ]
      ]
      expect(described_class.compose(replies, lead: lead, result: true)).to eq(
        "【結果】\nユイさんの対応メモによると、時計が動いた。\n\n【補足】\nBさんによると、昨日も同じ症状でした。\n\n" \
        "Cさんによると、予備があります。\n\nDさんによると、交換しますか？\n\nEさんによると、まだ交換していません。"
      )
    end

    it "例外の前提も発言者ごとに結果へ残し、通常の補足は元の順序で一度だけ表示する" do
      lead = [ "返却先を確認しました。", "ユイ", "result" ]
      rule = "マットは棚に戻します。ただし、濡れた場合はラックに掛けます。"
      pairs = [ [ "棚は入口です。", "ミナ", "reply" ], [ rule, "Candy", "reply" ], [ "ラックは奥です。", "ナオ", "reply" ] ]

      expect(described_class.compose(pairs, lead: lead, result: true)).to eq(
        "【結果】\nユイさんの記録によると、返却先を確認しました。\n\nCandyさんによると、#{rule}\n\n" \
        "【補足】\nミナさんによると、棚は入口です。\n\nナオさんによると、ラックは奥です。"
      )
    end

    it "最新の待機状態に条件を添え、以前のメモや仲間の提案を確定結果に変えない" do
      lead = [ "回答を待っています。", "ユイ", "progress" ]
      pairs = [
        [ "平日のみ使えました。", "ユイ", "progress" ],
        [ "休日なら受付に相談してはどうでしょう。", "ナオ", "reply" ]
      ]

      expect(described_class.compose(pairs, lead: lead)).to eq(
        "【現状】\nユイさんの対応メモによると、回答を待っています。\n\n" \
        "ユイさんの以前の対応メモによると、平日のみ使えました。\n\nナオさんから「休日なら受付に相談してはどうでしょう。」との提案がありました。"
      )
    end

    it "記録者と実施者を分け、補足がない場合は見出しも省く" do
      lead = [ "担当スタッフが修理しました。", "ユイ", "result" ]
      expect(described_class.compose([], lead: lead, result: true)).to eq(
        "【結果】\nユイさんの記録によると、担当スタッフが修理しました。"
      )
    end

    it "同文の発言者を初出順に重複なく残し、同じ顔ぶれの隣接する文章を続ける" do
      pairs = [
        [ "確認済み。", "B" ], [ "動きました。", "B" ], [ " 確認済み。", "A" ],
        [ "確認済み。", "B" ], [ "動きました。", "A" ]
      ]

      expect(described_class.compose(pairs)).to eq("【現状】\nBさん・Aさんによると、確認済み。動きました。")
    end

    it "名前に中黒が含まれる一人と同じ見た目の二人を混同しない" do
      pairs = [ [ "点検。", "A・B" ], [ "回答待ち。", "A" ], [ "回答待ち。", "B" ] ]
      expect(described_class.compose(pairs)).to eq("【現状】\nA・Bさんによると、点検。\n\nAさん・Bさんによると、回答待ち。")
    end

    it "空欄や空白だけの入力は署名も含めて省く" do
      empty = [ [ nil, "A" ], [ "", "B" ], [ "\t \r\n　\u00a0\uFEFF", "C" ] ]

      expect(described_class.compose([])).to eq("")
      expect(described_class.compose(empty)).to eq("")
      expect(described_class.compose(empty + [ %w[済み D] ])).to eq("【現状】\nDさんによると、済み")
    end

    it "本文と表示名の改行を空白にし、本文の中に見出しを作らない" do
      text = "　受付\r\n\r\n時計\r電池\u0085\u2028\u2029在庫\v\f確認\n"
      pairs = [ [ text, "テスト\u2028B" ], [ "受付 時計 電池 在庫 確認", "C" ] ]

      expect(described_class.compose(pairs)).to eq("【現状】\nテスト Bさん・Cさんによると、受付 時計 電池 在庫 確認")
    end

    it "否定や句読点の違いを同じ文とみなさず、記号や文末を勝手に補わない" do
      pairs = [ [ "交換した？", "A" ], [ "交換した。", "B" ], [ "交換していない", "C" ] ]

      expect(described_class.compose(pairs)).to eq("【現状】\nAさんによると、交換した？\n\nBさんによると、交換した。\n\nCさんによると、交換していない")
    end

    it "句読点がなくても連続した文章の型番と数量をつなげない" do
      pairs = [ [ "機種はA1", "A" ], [ "2台とも修理済みです。", "A" ] ]
      expect(described_class.compose(pairs)).to eq("【現状】\nAさんによると、機種はA1 2台とも修理済みです。")
    end

    it "本文や名前の記号を保持し、元の文字列を変更せず、HTML安全済みとしない" do
      text = "  <b>確認 & 修正</b>  ".freeze
      speaker = "<A>".freeze
      paragraph = described_class.compose([ [ text, speaker ] ])

      expect(paragraph).to eq("【現状】\n<A>さんによると、<b>確認 & 修正</b>")
      expect(paragraph).not_to be_html_safe
    end

    it "引用中の一人称を発言者に置き換えず、敬称を重ねない" do
      pairs = [ [ "私が受付に連絡しました。係員は「了解。私が修理します」と答えました。", "Candyさん" ] ]
      expect(described_class.compose(pairs)).to eq("【現状】\nCandyさんが受付に連絡しました。係員は「了解。私が修理します」と答えました。")
    end
  end

  describe ".supplement_attributions" do
    it "段落ごとに実際の発言者名を対応させ、本文の人名や連名らしい表示名を分解しない" do
      pairs = [
        [ "ミナさんが確認しました。", "A・B", "reply" ],
        [ "在庫があります。", "Candy", "reply" ], [ "在庫があります。", "ナオ", "reply" ],
        [ "平日のみです。", "ユイ", "progress" ]
      ]

      expected = [
        [ "A・Bさんによると、ミナさんが確認しました。", [ "A・B" ] ],
        [ "Candyさん・ナオさんによると、在庫があります。", %w[Candy ナオ] ]
      ]
      expect(described_class.supplement_attributions(pairs)).to eq(expected)
    end
  end
end
