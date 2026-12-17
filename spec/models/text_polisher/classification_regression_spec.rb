require "rails_helper"

RSpec.describe TextPolisher, "実API検証の分類を再構築した固定応答" do
  let(:http) { instance_double(Net::HTTP).as_null_object }

  before do
    adapter = TextPolisher::OpenAiResponses.new(api_key: "test-responses-key")
    allow(described_class).to receive(:adapter).and_return(adapter)
    allow(Net::HTTP).to receive(:new).with("api.openai.com", 443, nil).and_return(http)
  end

  # 実APIの応答全体は保存していないため、事例1〜4の固定応答は報告済みの分類から再構築した。
  # 当時の挙動を確認するため、書き直しは空にして原文を使う。

  it "事例1の改善しなかった対応、窓口の判明、未交換を順番どおりに掲載する" do
    tried_then_failed = "受付のラベルプリンターの文字がかすれるのでテープを入れ直したけど直りませんでした。"
    tried_then_found = "購入店に電話したら交換窓口を教えてもらいました。"
    pending = "まだ交換はしていません。"

    proposals = generate_from_fixed_response(
      [ [ tried_then_failed, tried_then_found, pending ] ], [ [ %w[tried found], %w[tried found], %w[status] ] ]
    )

    expected = publication([ "試したこと・分かったこと", tried_then_failed + tried_then_found ], [ "現在の状況", pending ])
    expect(proposals).to eq([ expected ])
  end

  it "事例2の不成功と次に観察した結果を順序どおりに残し、現在の利用状況を掲載する" do
    tried_then_failed = "朝から受付のタブレットで予約一覧が表示されなかったのでアプリを一度終了して再度開きましたが改善せず。"
    tried_then_found = "Wi-Fiを接続し直したら表示されました。"
    available = "今は普通に使えています。"

    proposals = generate_from_fixed_response(
      [ [ tried_then_failed, tried_then_found, available ] ], [ [ %w[tried found], %w[tried found], %w[status] ] ]
    )

    expected = publication([ "試したこと・分かったこと", tried_then_failed + tried_then_found ], [ "現在の状況", available ])
    expect(proposals).to eq([ expected ])
  end

  it "事例3の過去の成功と今回の不成功、提案、予備電池の場所、回答待ちを発言別に保持する" do
    past_success = "以前同じことがあった時は電池交換で直りました。"
    advice = "今回も電池を交換してみてはどうでしょう？"
    location = "予備の電池は受付の右側の引き出しにあります。"
    tried_then_failed = "電池を交換しましたが動きませんでした。"
    contact = "メーカーに問い合わせて現在回答待ちです。"

    proposals = generate_from_fixed_response(
      [ [ past_success, advice ], [ location ], [ tried_then_failed, contact ] ],
      [ [ %w[found], %w[advice] ], [ %w[found] ], [ %w[tried found], %w[tried status] ] ]
    )

    expected = [
      publication([ "分かったこと", past_success ], [ "提案・助言", advice ]),
      publication([ "分かったこと", location ]),
      publication([ "試したこと・分かったこと", tried_then_failed ], [ "試したこと・現在の状況", contact ])
    ]
    expect(proposals).to eq(expected)
  end

  it "事例4の口語を保持し、推測だけを分類なしの原文として区切る" do
    tried_then_failed = "更衣室のロッカー鍵まわらんかったので予備の鍵試したけどダメ。"
    tried_then_found = "受付にある別の鍵やったら開いた。"
    speculation = "番号似てるので間違えたっぽい。"
    available = "とりあえず開いたので使えてます"

    proposals = generate_from_fixed_response(
      [ [ tried_then_failed, tried_then_found, speculation, available ] ],
      [ [ %w[tried found], %w[tried found], %w[found], %w[status] ] ]
    )

    expected = publication(
      [ "試したこと・分かったこと", tried_then_failed + tried_then_found ],
      [ "原文（分類なし）", speculation ],
      [ "現在の状況", available ]
    )
    expect(proposals).to eq([ expected ])
  end

  it "別の設備でも、再起動の不成功と表示の回復、現在の動作を掲載し、原因の推測を分類しない" do
    tried_then_failed = "倉庫の搬送装置を再起動したが改善しなかった。"
    tried_then_found = "電源ケーブルを差し直したら表示された。"
    speculation = "おそらく接点に問題があると思う。"
    available = "現在は正常に動作しています。"

    proposals = generate_from_fixed_response(
      [ [ tried_then_failed, tried_then_found, speculation, available ] ],
      [ [ %w[tried found], %w[tried found], %w[found], %w[status] ] ]
    )

    expected = publication(
      [ "試したこと・分かったこと", tried_then_failed + tried_then_found ],
      [ "原文（分類なし）", speculation ],
      [ "現在の状況", available ]
    )
    expect(proposals).to eq([ expected ])
  end

  def generate_from_fixed_response(original_parts, classifications)
    expect(http).to receive(:request).once do |request|
      expect(sent_parts(request)).to eq(indexed_parts(original_parts, :text))
      fixed_response(classifications)
    end

    described_class.generate(texts: original_parts.map(&:join))
  end

  def sent_parts(request)
    payload = JSON.parse(request.body, symbolize_names: true)
    JSON.parse(payload.fetch(:input), symbolize_names: true)
  end

  def fixed_response(classifications)
    items = indexed_parts(classifications, :headings)
    content = { type: "output_text", text: { items: items }.to_json }
    body = { status: "completed", output: [ { type: "message", role: "assistant", content: [ content ] } ] }
    response = Net::HTTPOK.new("1.1", "200", "OK")
    allow(response).to receive(:body).and_return(body.to_json)
    response
  end

  def indexed_parts(sources, key)
    sources.map.with_index do |parts, source_index|
      values = parts.map.with_index do |value, part_index|
        part = { part_index: part_index, key => value }
        part.merge!(rewrite: "", ambiguities: [], candidates: []) if key == :headings
        part
      end
      { source_index: source_index, parts: values }
    end
  end

  def publication(*sections)
    sections.map { |heading, text| "■ #{heading}\n#{text}" }.join("\n\n")
  end
end
