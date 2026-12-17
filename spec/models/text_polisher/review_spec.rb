require "rails_helper"

RSpec.describe TextPolisher::Review do
  include ActiveSupport::Testing::TimeHelpers

  let(:earlier) { "前にも同じことがあって、電池を入れ直したら動きました。" }
  let(:advice) { "また止まったら、新しい電池に交換してみてはどうでしょうか。" }
  let(:context_key) { [ "consultation", 1, 2, [ 3, 4 ] ] }

  it "今回の提案から過去の電池交換を推測せず、該当箇所だけを補う" do
    review = described_class.new([ [ part("電池入れ替えてみたら？") ], [ part(earlier), part(advice) ] ])
    expect(review.questions.map(&:key)).to eq([ "1_0_battery" ])
    resolved = review.resolve({ "1_0_battery" => "same" }, {})
    expect(resolved).to eq([ "電池入れ替えてみたら？", "前にも同じことがあって、同じ電池を入れ直したら動きました。#{advice}" ])
    expect(review.texts.last).to eq("#{earlier}#{advice}")
  end

  it "AIが曖昧さを見落として書き直した場合も、補わない場合は原文に戻す" do
    review = described_class.new([ [ part(earlier).merge(text: "電池を交換しました。") ] ])
    expect(review.texts).to eq([ earlier ])
    expect(review.resolve({ "0_0_battery" => "keep" }, {})).to eq([ earlier ])
  end

  it "未交換・同じ電池・新品・助言・否定が明らかな箇所では確認を繰り返さない" do
    explicit = [ "同じ電池を入れ直しました。", "新品の乾電池を入れ替えました。", "電池を入れ直してみてはどうでしょうか。", "交換していません。" ]
    sources = explicit.map { |text| [ part(text, %w[battery]) ] }
    sources << [ part(earlier), part("電池はまだ交換していません。") ]
    expect(described_class.new(sources).questions).to be_empty
  end

  it "相談した人と設定を変えた人を区別する" do
    review = described_class.new([ [ part("担当者に相談し、設定を変えた。", %w[actor]) ] ])
    expect(review.resolve({ "0_0_actor" => "staff" }, {})).to eq([ "担当者に相談し、担当スタッフが設定を変えた。" ])
  end

  it "候補がない場合にも対象を補え、元の文章を保持する" do
    review = described_class.new([ [ part("交換しました。", %w[object]) ] ])
    key = review.questions.sole.key
    expect(review.resolve({ key => "custom" }, { key => "時計の電池" })).to eq([ "時計の電池を交換しました。" ])
    expect(review.texts).to eq([ "交換しました。" ])
    expect { review.resolve({ key => "custom" }, { key => "　" }) }.to raise_error(described_class::InvalidAnswer)
  end

  it "署名は利用者・相談・選択した版に限り1時間だけ有効" do
    review = described_class.new([ [ part(earlier) ], [ part(advice) ] ])
    token = review.sign(context_key)
    expect(described_class.restore(token, context_key).texts).to eq(review.texts)
    [ [ 9, 2, [ 3, 4 ] ], [ 1, 9, [ 3, 4 ] ], [ 1, 2, [ 4, 3 ] ] ].each do |other|
      expect { described_class.restore(token, [ "consultation", *other ]) }.to raise_error(described_class::Expired)
    end
    travel 61.minutes do
      expect { described_class.restore(token, context_key) }.to raise_error(described_class::Expired)
    end
  end

  def part(text, flags = [])
    { original: text, text: text, ambiguities: flags, candidates: [] }
  end
end
