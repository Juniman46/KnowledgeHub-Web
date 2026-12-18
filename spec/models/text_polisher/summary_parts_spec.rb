require "rails_helper"

RSpec.describe TextPolisher::SummaryParts do
  let(:omit) { { headings: %w[omit], rewrite: "", ambiguities: [], candidates: [] } }
  let(:found) { omit.merge(headings: %w[found]) }

  it "挨拶の省略後も訂正、食い違い、条件や対象、行為の出典を保つ" do
    texts = [ "こんにちは。受付が予備を渡し、講師が運びました。時計は交換しました。",
              "担当者が時計を点検した。交換していません。今日だけ18時からです。確認中です。" ]
    review = plan(texts, [ [ omit, omit, found ], [ omit, omit, omit, found ] ])
    expect(review.texts).to eq([ texts.first.delete_prefix("こんにちは。"), texts.last ])
    expect(review.evidence).to eq([ [ 1, 2 ], [ 0, 1, 2, 3 ] ])
  end

  it "省略候補の中の例外と、その前後の文脈を選択した原文に対応させて残す" do
    text = "通常は棚へ。例外があります。濡れたマットは乾燥ラックへ。"
    review = plan([ text ], [ [ omit, omit, found ] ])

    expect(review.texts).to eq([ text ])
    expect(review.evidence).to eq([ [ 0, 1, 2 ] ])
  end

  it "条件の対象を変えたり、原文にない条件を足した書き換えを戻す" do
    texts = [ "土曜日と日曜日は、土曜日のみ入れます。", "入室はスタッフです。" ]
    rewrites = [ "土曜日と日曜日は、日曜日のみ入れます。", "入室はスタッフのみです。" ]
    expect(plan(texts, rewrites.map { |draft| [ found.merge(rewrite: draft) ] }).texts).to eq(texts)
  end

  it "省略指定された追記で先行する復旧報告が覆った場合は現状として扱う" do
    [ "現在は使用停止中です。", "その後また真っ暗です。" ].each do |ending|
      text = "復旧しました。#{ending}"
      review = plan([ text ], [ [ found, omit ] ]).preserve_lead(0)
      expect(review.texts).to eq([ text ])
      expect(review.evidence).to eq([ [ 0, 1 ] ])
      expect(review.result_confirmed?(0)).to be(false)
    end
  end

  it "選択した発言を丸ごと省略できない" do
    expect(plan([ "青いテープです。" ], [ [ omit ] ]).texts).to eq([ "青いテープです。" ])
  end

  it "未知の動詞でも、担当者の発言を省略したり二人の行為を取り違えたりしない" do
    text = "ミナが開けた。受付がリストを読み、講師がシートを開けた。"
    swapped = "受付がリストを開け、講師がシートを読みました。"
    review = plan([ text ], [ [ omit, found.merge(rewrite: swapped) ] ])
    expect(review.evidence).to eq([ [ 0, 1 ] ])
    expect(review.texts).to eq([ text ])
  end

  it "複数の主体と行為を保った整文は採用し、明示された主語を聞き直さない" do
    text = "受付が予備を渡して講師が運んだ。担当者に相談し、ミナが設定を変えた。"
    draft = "受付が予備を渡し、講師が運びました。"
    review = plan([ text ], [ [ found.merge(rewrite: draft), found ] ])
    expect(review.questions).to be_empty
    expect(review.texts).to eq([ "#{draft}担当者に相談し、ミナが設定を変えた。" ])
  end

  it "相談先を実施者と推測した応答でも本人だけに確認し、わからなければ原文に戻す" do
    text = "担当者に相談し、設定を変えた。"
    draft = found.merge(rewrite: "担当者が設定を変えました。")
    review = plan([ text, text ], [ [ draft ], [ draft ] ]).only_confirm_sources([ 1 ])
    expect(review.questions.map(&:prompt)).to eq([ "設定を変えたのは誰ですか？" ])
    expect(review.texts).to eq([ text, text ])
    expect(review.resolve({ "1_0_actor" => "staff" }, {})).to eq([ text, "担当者に相談し、担当スタッフが設定を変えた。" ])
  end

  it "主語の確認が既にあるときに重ねて質問せず、直接共有には相談用の質問を追加しない" do
    texts = [ "担当者に相談し、設定を変更しました。" ]
    question = found.merge(ambiguities: %w[actor])
    expect(plan(texts, [ [ question ] ]).questions.map(&:key)).to eq([ "0_0_actor" ])
    expect(plan(texts, [ [ found ] ], summary: false).questions).to be_empty
  end

  it "「自分で」「ミナも」など行為者の情報がある場合に質問を追加しない" do
    text = "担当者に相談し、自分で設定を変えた。担当者に相談し、ミナも設定を変えた。"
    expect(plan([ text ], [ [ found, found ] ]).questions).to be_empty
  end

  it "省略指定と書き換えの併用、番号の不一致、直接共有での省略を拒否する" do
    expect { plan([ "おはよう。" ], [ [ omit.merge(rewrite: "完了") ] ]) }.to raise_error(TextPolisher::Error)
    expect { plan([ "おはよう。" ], [ [ omit.merge(part_index: 2) ] ]) }.to raise_error(TextPolisher::Error)
    expect { plan([ "おはよう。" ], [ [ omit ] ], summary: false) }.to raise_error(TextPolisher::Error)
  end

  def plan(texts, replies, summary: true)
    items = replies.map.with_index do |response, i|
      parts = response.map.with_index { |part, j| { part_index: j }.merge(part) }
      { source_index: i, parts: parts }
    end
    TextPolisher::Review.new(TextPolisher::SectionPlan.new(items, summary: summary).review(texts))
  end
end
