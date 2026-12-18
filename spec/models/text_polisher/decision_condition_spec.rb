require "rails_helper"

RSpec.describe TextPolisher::DecisionCondition do
  it "制限、期限、例外、禁止や前提を示す言い回しを拾う" do
    [
      "休日の場合は裏口へ。", "故障のときは受付へ。", "返却の際は袋に入れます。", "休日なら別室へ。",
      "受付が終わらない限り待機。", "平日を除く。", "当番以外は見学。", "午前中だけ利用可。", "18時までです。",
      "濡れたら乾燥ラックへ。", "休日は裏口へ。", "通常は受付です。", "現在は使用停止中です。", "許可後に再開します。",
      "再発しました。", "稼働を見合わせてください。", "予約者だけ入室可に変更されていました。",
      "棚に戻さず、奥へ。", "棚には戻さない", "館内専用です。", "許可がなければ入れません。", "出口は使用禁止。", "例外として当日は受付へ。", "担当者のみ。"
    ].each { |text| expect(described_class.match?(text)).to be(true), text }
  end

  it "単なる時刻変更の経緯は補足とし、同じ発言に続く利用制限は見落とさない" do
    report = "隣のクラスは今日だけ19時から18時に変更されていました。"
    expect(described_class.match?(report)).to be(false)
    expect(described_class.match?("#{report}使えるのは赤いリングだけです。")).to be(true)
    expect(described_class.match?("受付に予備が1個あります。")).to be(false)
  end
end
