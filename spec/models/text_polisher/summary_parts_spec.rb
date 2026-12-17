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

  it "選択した発言を丸ごと省略できない" do
    expect(plan([ "青いテープです。" ], [ [ omit ] ]).texts).to eq([ "青いテープです。" ])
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
