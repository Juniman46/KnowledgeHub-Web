require "rails_helper"

RSpec.describe TextPolisher do
  it "接続先が設定されていないときは掲載案を作らない" do
    expect { described_class.generate(texts: [ "備品の状況を確認しました。" ]) }
      .to raise_error(TextPolisher::Unavailable)
  end

  it "開発環境以外では有効化フラグとキーがあっても接続しない" do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with("TEXT_POLISHER_OPENAI_ENABLED").and_return("1")
    allow(ENV).to receive(:[]).with("OPENAI_API_KEY").and_return("test-responses-key")
    expect(TextPolisher::OpenAiResponses).not_to receive(:new)

    expect { described_class.generate(texts: [ "入力本文" ]) }.to raise_error(TextPolisher::Unavailable)
  end

  it "本文以外の情報や空欄を含む入力は呼び出し前に拒否する" do
    adapter = double("掲載案の生成")
    allow(described_class).to receive(:adapter).and_return(adapter)
    expect(adapter).not_to receive(:call)

    [ [], [ "  " ], [ { body: "本文", author: "テスト用の署名" } ] ].each do |invalid|
      expect { described_class.generate(texts: invalid) }.to raise_error(TextPolisher::InvalidInput)
    end
  end

  {
    "未交換と記載した例" => [
      [ "架空の備品について購入店に問い合わせて交換窓口が分かりました。部品の交換はまだ行っていません" ],
      [ "架空の備品について購入店に問い合わせて、交換窓口が分かりました。\n部品の交換はまだ行っていません。" ]
    ],
    "交換の実施状況は未記載の例" => [
      [ "購入店に問い合わせて、交換窓口が分かった" ],
      [ "購入店に問い合わせて、交換窓口が分かった。" ]
    ],
    "仲間の提案と本人の経過を別々に選んだ例" => [
      [ "メーカーに交換を依頼してみてはどうでしょう？", "購入店に電話して交換窓口を案内してもらえました。窓口からの回答を待っています" ],
      [ "メーカーに交換を依頼してみてはどうでしょう？", "購入店に電話して、交換窓口を案内してもらえました。\n窓口からの回答を待っています。" ]
    ]
  }.each do |scenario, (sources, proposals)|
    it "#{scenario}で本文だけを渡し、テスト用の掲載案を同じ順番で返す" do
      adapter = double("掲載案の生成")
      allow(described_class).to receive(:adapter).and_return(adapter)
      expect(adapter).to receive(:call).with(texts: sources).once.and_return(proposals)

      expect(described_class.generate(texts: sources)).to eq(proposals)
    end
  end

  it "数が合わない掲載案、空の本文、別の項目を含む応答を採用しない" do
    adapter = double("掲載案の生成")
    allow(described_class).to receive(:adapter).and_return(adapter)
    [ [], [ "一つ目", "二つ目" ], [ " " ], [ { author: "他人", body: "掲載案" } ] ].each do |invalid|
      allow(adapter).to receive(:call).and_return(invalid)
      expect { described_class.generate(texts: [ "入力本文" ]) }.to raise_error(TextPolisher::Error)
    end
  end

  it "生成側が作業用の文字列を変更してから失敗しても、元の入力本文を保つ" do
    sources = [ "購入店に問い合わせました。" ]
    failing_adapter = lambda do |texts:|
      texts.first.replace("作業中の本文")
      raise Timeout::Error
    end
    allow(described_class).to receive(:adapter).and_return(failing_adapter)

    expect { described_class.generate(texts: sources) }.to raise_error(TextPolisher::Timeout)
    expect(sources).to eq([ "購入店に問い合わせました。" ])
  end

  {
    Timeout::Error => TextPolisher::Timeout,
    IOError => TextPolisher::ConnectionFailed,
    SocketError => TextPolisher::ConnectionFailed,
    Errno::ECONNRESET => TextPolisher::ConnectionFailed,
    TextPolisher::QuotaExceeded => TextPolisher::QuotaExceeded
  }.each do |adapter_error, expected_error|
    it "#{adapter_error}で外部のエラー詳細を含まない案内を返す" do
      adapter = double("掲載案の生成")
      allow(described_class).to receive(:adapter).and_return(adapter)
      allow(adapter).to receive(:call).and_raise(adapter_error, "非公開のエラー詳細")
      expect { described_class.generate(texts: [ "入力本文" ]) }
        .to raise_error(expected_error, expected_error::MESSAGE)
    end
  end
end
