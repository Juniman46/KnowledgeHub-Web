require "rails_helper"

RSpec.describe TextPolisher::SectionPlan do
  it "本文、数字、日時、空白、発言順を変えずに文の番号を付ける" do
    first = "12月14日 9:30に購入店へ電話しました。\r\n回答待ちです。"
    second = "交換を依頼してはどうでしょう？"

    indexed = described_class.sources([ first, second ])
    expected = [
      { source_index: 0, parts: [
        { part_index: 0, text: "12月14日 9:30に購入店へ電話しました。" },
        { part_index: 1, text: "\r\n回答待ちです。" }
      ] },
      { source_index: 1, parts: [ { part_index: 0, text: second } ] }
    ]
    expect(indexed).to eq(expected)
  end

  { "「" => "」", "『" => "』", "“" => "”", '"' => '"' }.each do |opening, closing|
    it "引用符#{opening}#{closing}の内側では分割せず、引用の前後を判定する" do
      before_quote = "受付で状況を聞きました。"
      quoted = "担当者から#{opening}端末は止まっていますか？ 再起動してみてください。#{closing}と言われました。"
      after_quote = "\r\n  まだ再起動していません。"
      other_source = "別の端末は動作しています。"
      texts = [ before_quote + quoted + after_quote, other_source ]
      plan = described_class.new([ item(0, [ "tried" ], [ "tried" ], [ "status" ]), item(1, [ "status" ]) ])
      expected = "■ 試したこと\n#{before_quote}\n\n■ 原文（分類なし）\n#{quoted}\n\n■ 現在の状況\n#{after_quote}"
      expected_indexed = [
        { source_index: 0, parts: [
          { part_index: 0, text: before_quote }, { part_index: 1, text: quoted }, { part_index: 2, text: after_quote }
        ] },
        { source_index: 1, parts: [ { part_index: 0, text: other_source } ] }
      ]

      expect(described_class.sources(texts)).to eq(expected_indexed)
      expect(plan.render(texts)).to eq([ expected, "■ 現在の状況\n#{other_source}" ])
    end
  end

  {
    "閉じていない引用" => "担当者から『再起動してください。まだ再起動していません。",
    "対応する開きがない引用" => "再起動してください』と言われました。まだ再起動していません。",
    "開きと閉じが異なる引用" => "担当者から『再起動してください」と言われました。まだ再起動していません。",
    "入れ子の引用" => "担当者から「『再起動してください。』と伝えてください」と言われました。まだ再起動していません。",
    "エスケープした直線の引用符" => '担当者から"端末の表示は\"停止\"です。"と聞きました。まだ再起動していません。',
    "複数組の直線の引用符" => '担当者から"端末は"停止"です。"と聞きました。まだ再起動していません。',
    "括弧付きの本文" => "端末（予備機）を確認しました。まだ再起動していません。"
  }.each do |scenario, text|
    it "#{scenario}は発言全体を分類なしで保持する" do
      plan = described_class.new([ item(0, [ "tried" ]) ])

      expect(described_class.sources([ text ])).to eq([ { source_index: 0, parts: [ { part_index: 0, text: text } ] } ])
      expect(plan.render([ text ])).to eq([ text ])
    end
  end

  it "分けにくい一文はそのまま複合見出しに置き、見出しを所定の順番で表示する" do
    action_and_finding = "備品の調子が悪かったので購入店に問い合わせたところ交換窓口が分かりました。"
    status = "部品はまだ交換していません。"
    plan = described_class.new([ item(0, %w[found tried], [ "status" ]) ])

    expect(plan.render([ action_and_finding + status ]))
      .to eq([ "■ 試したこと・分かったこと\n#{action_and_finding}\n\n■ 現在の状況\n#{status}" ])
  end

  it "現在の状況を示す未知の言い回しでも、矛盾がなければ提案された見出しを付ける" do
    text = "予備の端末で受付を回せるようになりました。"
    plan = described_class.new([ item(0, [ "status" ]) ])

    expect(plan.render([ text ])).to eq([ "■ 現在の状況\n#{text}" ])
  end

  it "複合分類では提案を実施扱いする見出しだけを取り除く" do
    text = "交換を依頼してはどうでしょう？"
    plan = described_class.new([ item(0, %w[tried advice]) ])

    expect(plan.render([ text ])).to eq([ "■ 提案・助言\n#{text}" ])
  end

  it "提案と現在の状況を話者ごとに示し、未交換と交換済みの原文を区別する" do
    texts = [ "交換を依頼してはどうでしょう？", "部品は未交換です。", "予備機は交換済みです。" ]
    plan = described_class.new([ item(0, [ "advice" ]), item(1, [ "status" ]), item(2, [ "status" ]) ])
    expected = [ "■ 提案・助言\n#{texts[0]}", "■ 現在の状況\n#{texts[1]}", "■ 現在の状況\n#{texts[2]}" ]

    expect(plan.render(texts)).to eq(expected)
  end

  it "隣接する同一見出しだけをまとめ、元の空白と改行を保持する" do
    text = "回答待ちです。\r\n  部品はまだ交換していません。"
    plan = described_class.new([ item(0, [ "status" ], [ "status" ]) ])

    expect(plan.render([ text ])).to eq([ "■ 現在の状況\n#{text}" ])
  end

  {
    "提案を実施扱い" => [ "交換を依頼してはどうでしょう？", %w[tried] ],
    "照会先の判明を実施状況扱い" => [ "交換窓口が分かりました。", %w[status] ],
    "回答待ちを結果扱い" => [ "窓口からの回答を待っています。", %w[found] ],
    "疑問を結果扱い" => [ "交換窓口が分かりましたか？", %w[found] ],
    "希望を実施扱い" => [ "担当者が交換したがっている。", %w[tried] ],
    "将来の行動を実施扱い" => [ "部品を交換した後に連絡します。", %w[tried] ],
    "仮定された完了を現在の状況扱い" => [ "点検した場合は交換が完了しました。", %w[status] ],
    "引用された情報を事実扱い" => [ "「交換しました。」と書かれていました。", %w[tried] ],
    "分類を見送り" => [ "情報を整理しました。", [] ]
  }.each do |scenario, (text, headings)|
    it "#{scenario}の場合は見出しを付けず原文で返す" do
      plan = described_class.new([ item(0, headings) ])

      expect(plan.render([ text ])).to eq([ text ])
    end
  end

  it "発言ごとに分類し、確定事項として扱えない推測は原文として見出しから区切る" do
    texts = [ "点検しました。予備の端子は合わないっぽい。", "回答待ちです。" ]
    plan = described_class.new([ item(0, [ "tried" ], [ "found" ]), item(1, [ "status" ]) ])
    expected = "■ 試したこと\n点検しました。\n\n■ 原文（分類なし）\n予備の端子は合わないっぽい。"

    expect(plan.render(texts)).to eq([ expected, "■ 現在の状況\n#{texts[1]}" ])
  end

  it "同じ見出しが原文を挟む場合は分け、連続する原文と空白をそのまままとめる" do
    first = "回答待ちです。"
    unclassified = "\r\n  次の方へ。\t詳細は後ほど。"
    last = "部品はまだ交換していません。"
    plan = described_class.new([ item(0, [ "status" ], [], [], [ "status" ]) ])
    expected = "■ 現在の状況\n#{first}\n\n■ 原文（分類なし）\n#{unclassified}\n\n■ 現在の状況\n#{last}"

    expect(plan.render([ first + unclassified + last ])).to eq([ expected ])
  end

  it "発言中のすべての分類が保留または矛盾なら元の本文だけを返す" do
    text = "  点検しました。\r\n次の方へ。 "
    plan = described_class.new([ item(0, [ "advice" ], []) ])

    expect(plan.render([ text ])).to eq([ text ])
  end

  it "部分採用できる発言が先にあっても、後続の発言で文番号が重複したら全体を拒否する" do
    texts = [ "点検しました。次の方へ。", "回答待ちです。部品はまだ交換していません。" ]
    invalid = item(1, [ "status" ], [ "status" ])
    invalid[:parts].last[:part_index] = 0
    plan = described_class.new([ item(0, [ "tried" ], []), invalid ])

    expect { plan.render(texts) }.to raise_error(TextPolisher::Error)
  end

  it "提案された見出しの重複や未定義の値を拒否する" do
    [ %w[status status], %w[unknown], [ { status: true } ] ].each do |headings|
      plan = described_class.new([ item(0, headings) ])

      expect { plan.render([ "未交換です。" ]) }.to raise_error(TextPolisher::Error)
    end
  end

  {
    "書き直しが欠落している" => {},
    "書き直しがnullになっている" => { rewrite: nil },
    "書き直しが配列になっている" => { rewrite: [ "点検しました。" ] },
    "余分な発言者情報が含まれる" => { rewrite: "点検しました。", speaker: "別の人" }
  }.each do |problem, fields|
    it "後続の文で#{problem}場合は応答全体を拒否する" do
      source = item(0, [ "tried" ])
      source[:parts] << { part_index: 1, headings: [ "tried" ], ambiguities: [], candidates: [] }.merge(fields)
      plan = described_class.new([ source ])

      expect { plan.render([ "電池を外しました。点検しました。" ]) }.to raise_error(TextPolisher::Error)
    end
  end

  describe "#review" do
    it "発言と部分の順で安全な文を返し、対象の候補は同じ発言の本文にあるものだけにする" do
      first = "時計とタイマーを確認した。"
      second = "それを交換した。"
      other = "受付の電池を交換しました。"
      source = item(0, %w[tried], %w[tried])
      source[:parts].first[:rewrite] = "時計とタイマーを確認しました。"
      source[:parts].last.merge!(ambiguities: %w[object], candidates: %w[時計 電池 タイマー], rewrite: "時計を交換しました。")
      plan = described_class.new([ source, item(1, %w[tried]) ])

      review = plan.review([ first + second, other ])

      expect(review.map(&:size)).to eq([ 2, 1 ])
      expect(review.flatten.pluck(:original)).to eq([ first, second, other ])
      expect(review.flatten.pluck(:text)).to eq([ "時計とタイマーを確認しました。", second, other ])
      expect(review.first.last).to include(ambiguities: %w[object], candidates: %w[時計 タイマー])
    end

    it "対象が不明なら空の候補を許し、本文内でも制御文字やタグを含む候補は使わない" do
      source = item(0, %w[tried], %w[tried])
      source[:parts].first.merge!(ambiguities: %w[object], candidates: [ "<b>", "タイマー\n時計" ])
      source[:parts].last[:ambiguities] = %w[object]
      plan = described_class.new([ source ])

      review = plan.review([ "<b>タイマー\n時計を確認。それを交換した。" ])

      expect(review.first.pluck(:candidates)).to eq([ [], [] ])
      expect(review.first.pluck(:ambiguities)).to eq([ %w[object], %w[object] ])
    end

    it "確認のない部分でも危険な書き直しや誤った分類をそのまま通さない" do
      source = item(0, %w[status], %w[tried advice])
      source[:parts].first[:rewrite] = "部品を交換しました。"
      source[:parts].last[:rewrite] = "電池を交換しました。"
      plan = described_class.new([ source ])
      original = "部品は未交換です。電池を交換してはどうでしょう？"

      result = plan.review([ original ]).first
      expect(result.pluck(:text).join).to eq(original)
      expect(result.pluck(:headings)).to eq([ %w[status], %w[advice] ])
    end

    {
      "未知の確認項目" => { ambiguities: %w[who] },
      "重複した確認項目" => { ambiguities: %w[actor actor] },
      "文字列の確認項目" => { ambiguities: "actor" },
      "nullの候補一覧" => { candidates: nil },
      "数値の候補" => { candidates: [ 1 ] },
      "重複した候補" => { candidates: %w[時計 時計] },
      "4件の候補" => { candidates: %w[時計 針 電池 枠] },
      "長過ぎる候補" => { candidates: [ "針" * 21 ] }
    }.each do |problem, fields|
      it "#{problem}を含む場合は全体を拒否する" do
        source = item(0, %w[tried])
        source[:parts].first.merge!(ambiguities: %w[object]).merge!(fields)
        plan = described_class.new([ source ])

        expect { plan.review([ "それを交換しました。" ]) }.to raise_error(TextPolisher::Error)
      end
    end
  end

  def item(index, *labels)
    parts = labels.map.with_index do |headings, part_index|
      { part_index: part_index, headings: headings, rewrite: "", ambiguities: [], candidates: [] }
    end
    { source_index: index, parts: parts }
  end
end
