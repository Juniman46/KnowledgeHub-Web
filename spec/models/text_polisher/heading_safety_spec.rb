require "rails_helper"

RSpec.describe TextPolisher::HeadingSafety do
  {
    "車輪に注油したが改善しなかった。" => %w[tried found],
    "電源を再起動しましたが動きませんでした。" => %w[tried found],
    "配線を接続し直したけど直りませんでした。" => %w[tried found],
    "別のアダプターを試したけどダメ。" => %w[tried found],
    "扉を調整しましたが改善せず。" => %w[tried found],
    "端末を再起動したら表示された。" => %w[tried found],
    "合鍵を試したら開いた。" => %w[tried found],
    "備品を点検したところ設定の違いが分かった。" => %w[tried found],
    "担当者に連絡したら受付番号を教えてもらいました。" => %w[tried found],
    "今は使えています。" => %w[status],
    "現在は正常に動作しています。" => %w[status],
    "復旧後はとりあえず使えてます。" => %w[status],
    "現在回答待ちです。" => %w[status],
    "予備のケーブルは倉庫の棚にあります。" => %w[found],
    "交換用の在庫が2個あると確認できました。" => %w[found],
    "担当窓口の内線番号を教えてもらいました。" => %w[found],
    "前回は清掃で直りました。" => %w[found],
    "点検を依頼してはどうでしょう？" => %w[advice],
    "担当者へ点検を依頼しました。" => %w[tried],
    "点検はまだ実施していません。" => %w[status]
  }.each do |text, headings|
    it "#{text}に対してAIが提案した #{headings.join(' / ')} を保持する" do
      expect(described_class.filter(text, headings)).to eq(headings)
    end
  end

  {
    "番号似てるので間違えたっぽい。" => %w[found],
    "原因が分かったかもしれない。" => %w[found],
    "再起動したら表示されたと思う。" => %w[tried found],
    "倉庫にある可能性がある。" => %w[found status],
    "おそらく別のケーブルに差し替えたら表示された。" => %w[tried found],
    "電源を入れ直したら表示されたそうです。" => %w[tried found],
    "点検はしていませんが動きませんでした。" => %w[tried],
    "電話したら受付番号を確認します。" => %w[tried found],
    "再起動したらエラー画面が表示されるはずです。" => %w[tried found],
    "交換した後に担当者へ連絡します。" => %w[tried],
    "エラーの原因は設定にあります。" => %w[found],
    "故障の原因は受付の棚にあります。" => %w[found],
    "電池を交換するよう教えてもらいました。" => %w[tried found],
    "交換を依頼しましたか？" => %w[tried],
    "今は正常に動作していますか？" => %w[status],
    "部品が古かったが、まだ交換していません。" => %w[tried],
    "交換は明日行います。" => %w[tried],
    "担当者が点検を終えたと聞きました。" => %w[tried found],
    "点検しました。" => %w[advice]
  }.each do |text, headings|
    it "#{text}を #{headings.join(' / ')} として採用しない" do
      expect(described_class.filter(text, headings)).to be_empty
    end
  end

  {
    "点検はしていませんが動きませんでした。" => [ %w[tried found], %w[found] ],
    "部品を交換したが、まだ点検していません。" => [ %w[tried status], %w[tried status] ],
    "購入店に電話して交換はしていません。" => [ %w[tried status], %w[tried status] ],
    "購入店に電話したが、交換は明日行います。" => [ %w[tried status], %w[tried status] ],
    "窓口に問い合わせて現在回答待ちです。" => [ %w[tried found status], %w[tried status] ],
    "交換窓口が分かりましたが、回答待ちです。" => [ %w[found status], %w[found status] ],
    "点検しましたが交換を依頼してはどうでしょう？" => [ %w[tried advice], %w[tried advice] ],
    "以前は電池交換で直りました。" => [ %w[tried found status], %w[found] ],
    "以前は電池交換で直りましたが、今回は動きません。" => [ %w[found status], %w[found status] ]
  }.each do |text, (headings, expected)|
    it "#{text}に提案された分類を文脈に応じて残す" do
      expect(described_class.filter(text, headings)).to eq(expected)
    end
  end
end
