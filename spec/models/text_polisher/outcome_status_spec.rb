require "rails_helper"

RSpec.describe TextPolisher::OutcomeStatus do
  def statement(text, labels = %w[status])
    { original: text, headings: labels }
  end

  it "長いメモは末尾の有効な状態を優先し、挨拶の省略は無視する" do
    done = statement("復旧しました。")
    waiting = statement("今は業者からの回答を待っています。")
    expect(described_class.confirmed?([ done, waiting ])).to be(false)
    expect(described_class.confirmed?([ waiting, done, { omitted: true } ])).to be(true)
  end

  it "分類なしや助言を結果として扱わず、書き直しによる結果の追加を許さない" do
    expect(described_class.confirmed?([ statement("復旧しました。", []) ])).to be(false)
    expect(described_class.confirmed?([ statement("復旧しました。", %w[advice found]) ])).to be(false)
    expect(described_class.confirmed?([ statement("復旧したら連絡します。").merge(text: "復旧しました。") ])).to be(false)
  end

  it "過去の成功、予定、未実施、途中経過から今回の結果を断定しない" do
    [
      "前回は復旧しました。", "昨年も修理した。", "調査中です。", "このあと修理予定です。", "これは要交換。",
      "まだ動きません。", "未復旧。", "窓口に問い合わせました。", "修理してはどうでしょう？"
    ].each do |text|
      expect(described_class.confirmed?([ statement(text) ])).to be(false), text
    end
  end

  it "結果は成功と失敗のどちらも扱う" do
    [ "7個そろいました。", "電池を交換しました。", "電池を入れ直しても動きませんでした。" ].each do |text|
      expect(described_class.confirmed?([ statement(text) ])).to be(true), text
    end
  end
end
