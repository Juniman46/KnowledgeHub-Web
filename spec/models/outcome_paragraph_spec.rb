require "rails_helper"

RSpec.describe OutcomeParagraph do
  describe ".compose" do
    it "5人以上が選ばれても、渡された順に一つの段落にする" do
      pairs = [
        [ "時計が動いた。", "ユイ" ], [ "昨日も同じ症状でした。", "B" ],
        [ "予備があります。", "C" ], [ "交換しますか？", "D" ], [ "まだ交換していません。", "E" ]
      ]

      expect(described_class.compose(pairs)).to eq(
        "時計が動いた。（ユイ）昨日も同じ症状でした。（B）予備があります。（C）交換しますか？（D）まだ交換していません。（E）"
      )
    end

    it "本人が補った結果と直後の本人の記録を一つの署名にし、別の人を挟んだ発言は移動しない" do
      pairs = [ [ "復旧。", "A" ], [ "交換なし。", "A" ], [ "点検は？", "B" ], [ "明日です。", "A" ] ]

      expect(described_class.compose(pairs)).to eq("復旧。交換なし。（A）点検は？（B）明日です。（A）")
    end

    it "同文の発言者を初出順に重複なく残し、同じ顔ぶれの隣接する文章を続ける" do
      pairs = [
        [ "確認済み。", "B" ], [ "動きました。", "B" ], [ " 確認済み。", "A" ],
        [ "確認済み。", "B" ], [ "動きました。", "A" ]
      ]

      expect(described_class.compose(pairs)).to eq("確認済み。動きました。（B・A）")
    end

    it "名前に中黒が含まれる一人と同じ見た目の二人を混同しない" do
      pairs = [ [ "点検。", "A・B" ], [ "回答待ち。", "A" ], [ "回答待ち。", "B" ] ]

      expect(described_class.compose(pairs)).to eq("点検。（A・B）回答待ち。（A・B）")
    end

    it "空欄や空白だけの入力は署名も含めて省く" do
      empty = [ [ nil, "A" ], [ "", "B" ], [ "\t \r\n　\u00a0\uFEFF", "C" ] ]

      expect(described_class.compose([])).to eq("")
      expect(described_class.compose(empty)).to eq("")
      expect(described_class.compose(empty + [ %w[済み D] ])).to eq("済み（D）")
    end

    it "本文と表示名の連続改行を空白一つにし、区切り文字による段落を残さない" do
      text = "　受付\r\n\r\n時計\r電池\u0085\u2028\u2029在庫\v\f確認\n"
      pairs = [ [ text, "テスト\u2028B" ], [ "受付 時計 電池 在庫 確認", "C" ] ]

      expect(described_class.compose(pairs)).to eq("受付 時計 電池 在庫 確認（テスト B・C）")
    end

    it "否定や句読点の違いを同じ文とみなさず、記号や文末を勝手に補わない" do
      pairs = [ [ "交換した？", "A" ], [ "交換した。", "B" ], [ "交換していない", "C" ] ]

      expect(described_class.compose(pairs)).to eq("交換した？（A）交換した。（B）交換していない（C）")
    end

    it "句読点がなくても連続した文章の型番と数量をつなげない" do
      pairs = [ [ "機種はA1", "A" ], [ "2台とも修理済みです。", "A" ] ]
      expect(described_class.compose(pairs)).to eq("機種はA1 2台とも修理済みです。（A）")
    end

    it "本文や名前の記号を保持し、元の文字列を変更せず、HTML安全済みとしない" do
      text = "  <b>確認 & 修正</b>  ".freeze
      speaker = "<A>".freeze
      paragraph = described_class.compose([ [ text, speaker ] ])

      expect(paragraph).to eq("<b>確認 & 修正</b>（<A>）")
      expect(paragraph).not_to be_html_safe
    end
  end
end
