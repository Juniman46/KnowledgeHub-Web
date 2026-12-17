require "rails_helper"

RSpec.describe TextPolisher::OpenAiResponses do
  let(:sources) { [ "交換窓口が分かりました。部品はまだ交換していません。", "窓口からの回答を待っています。" ] }
  let(:proposals) do
    [
      "■ 分かったこと\n交換窓口が分かりました。\n\n■ 現在の状況\n部品はまだ交換していません。",
      "■ 現在の状況\n窓口からの回答を待っています。"
    ]
  end
  let(:adapter) { described_class.new(api_key: "test-responses-key") }
  let(:http) { Net::HTTP.new("api.openai.com", 443, nil) }

  before do
    allow(TextPolisher).to receive(:adapter).and_return(adapter)
    allow(Net::HTTP).to receive(:new).with("api.openai.com", 443, nil).and_return(http)
  end

  it "番号付きの原文だけを送り、分類の固定応答から元の順番で掲載案を組み立てる" do
    response = api_response
    expect(http).to receive(:request).once do |request|
      payload = JSON.parse(request.body, symbolize_names: true)
      expect_api_settings(payload)
      expect_parts_only(payload)
      response
    end

    expect(TextPolisher.generate(texts: sources)).to eq(proposals)
  end

  it "書き直した文を掲載案に使い、同じ発言の書き直しが空の文は原文を残す" do
    original = "購入店に問い合わせたら、交換窓口が分かった。"
    rewrite = "購入店に問い合わせたところ、交換窓口が分かりました。"
    pending = "部品はまだ交換していません。"
    items = classified_items([ 0, 1 ])
    items.first[:parts].first.merge!(headings: %w[tried found], rewrite: rewrite)
    expect(http).to receive(:request).once.and_return(api_response(items))

    result = TextPolisher.generate(texts: [ original + pending, sources.last ])
    expect(result).to eq([ "■ 試したこと・分かったこと\n#{rewrite}\n\n■ 現在の状況\n#{pending}", proposals.last ])
  end

  it "1回の応答で実行者と電池の確認事項を得て、確認が必要な文の書き直しは採用しない" do
    sentence = "担当者に相談して電池を入れ替えた。"
    part = { part_index: 0, headings: %w[tried], rewrite: "担当者が新品の電池に交換しました。",
             ambiguities: %w[actor battery], candidates: [] }
    expect(http).to receive(:request).once.and_return(api_response([ { source_index: 0, parts: [ part ] } ]))

    plan = adapter.call(texts: [ sentence ])

    part = { text: sentence, original: sentence, ambiguities: %w[actor battery], candidates: [], headings: %w[tried] }
    expect(plan.review([ sentence ])).to eq([ [ part ] ])
  end

  %i[ambiguities candidates].each do |field|
    it "1か所でも#{field}が欠落した応答は全体を拒否する" do
      items = classified_items([ 0, 1 ])
      items.last[:parts].last.delete(field)
      expect(http).to receive(:request).once.and_return(api_response(items))

      expect { adapter.call(texts: sources).review(sources) }.to raise_error(TextPolisher::Error)
    end
  end

  { "逆順" => [ 1, 0 ], "番号重複" => [ 0, 0 ], "未知の番号" => [ 0, 2 ] }.each do |problem, indices|
    it "件数が合っていても#{problem}の応答を採用しない" do
      expect(http).to receive(:request).and_return(api_response(classified_items(indices)))

      expect { TextPolisher.generate(texts: sources) }.to raise_error(TextPolisher::Error)
    end
  end

  it "出力上限で途中終了した応答は分類が読めても採用しない" do
    response = api_response(status: "incomplete", incomplete_details: { reason: "max_output_tokens" })
    expect(http).to receive(:request).and_return(response)

    expect { TextPolisher.generate(texts: sources) }.to raise_error(TextPolisher::Error)
  end

  it "通信全体の15秒の期限を超えたら再試行せず原文保存用のエラーにする" do
    expect(Timeout).to receive(:timeout).with(15).and_wrap_original do |timer, _seconds, &request|
      timer.call(0.02, &request)
    end
    expect(http).to receive(:request).once do
      sleep 0.25
    end

    expect { TextPolisher.generate(texts: sources) }.to raise_error(TextPolisher::Timeout)
  end

  it "拒否を掲載案にしない" do
    refusal = { type: "refusal", refusal: "固定の拒否応答" }
    expect(http).to receive(:request).and_return(api_response(content: refusal))

    expect { TextPolisher.generate(texts: sources) }.to raise_error(TextPolisher::Error)
  end

  it "壊れたJSONの内容を例外に残さない" do
    response = Net::HTTPOK.new("1.1", "200", "OK")
    allow(response).to receive(:body).and_return("{固定の異常応答")
    expect(http).to receive(:request).and_return(response)

    expect { TextPolisher.generate(texts: sources) }.to raise_error(TextPolisher::Error) do |error|
      expect(error.cause).to be_nil
    end
  end

  it "利用制限のHTTP応答は公開用のエラーにする" do
    expect(http).to receive(:request).and_return(Net::HTTPTooManyRequests.new("1.1", "429", "Too Many Requests"))

    expect { TextPolisher.generate(texts: sources) }.to raise_error(TextPolisher::QuotaExceeded)
  end

  def expect_api_settings(payload)
    expect(payload).to include(
      model: "gpt-6-luna", store: false, max_output_tokens: 4096, reasoning: { effort: "none" }
    )
    format = payload.dig(:text, :format)
    expect(format).to include(type: "json_schema", strict: true)
    expect_proposal_schema(format)
    expect(http.max_retries).to eq(0)
  end

  def expect_proposal_schema(format)
    part = format.dig(:schema, :properties, :items, :items, :properties, :parts, :items)
    keys = %w[part_index headings rewrite ambiguities candidates]
    expect(part).to include(required: match_array(keys), additionalProperties: false)
    expect(part.fetch(:properties).keys).to match_array(keys.map(&:to_sym))
    expect_property_types(part.fetch(:properties))
  end

  def expect_property_types(properties)
    expect(properties.dig(:rewrite, :type)).to eq("string")
    expect(properties.dig(:ambiguities, :items, :enum)).to contain_exactly("actor", "object", "battery")
    expect(properties.fetch(:candidates)).to eq(type: "array", maxItems: 3, items: { type: "string", maxLength: 20 })
  end

  def expect_parts_only(payload)
    expected_parts = [ [ "交換窓口が分かりました。", "部品はまだ交換していません。" ], [ "窓口からの回答を待っています。" ] ]
    expected_sources = expected_parts.map.with_index do |texts, source_index|
      parts = texts.map.with_index { |text, part_index| { part_index: part_index, text: text } }
      { source_index: source_index, parts: parts }
    end
    expect(JSON.parse(payload.fetch(:input), symbolize_names: true)).to eq(expected_sources)
  end

  def api_response(items = classified_items([ 0, 1 ]), status: "completed", incomplete_details: nil, content: nil)
    content ||= { type: "output_text", text: { items: items }.to_json }
    response = Net::HTTPOK.new("1.1", "200", "OK")
    allow(response).to receive(:body).and_return({
      status: status, incomplete_details: incomplete_details,
      output: [ { type: "message", role: "assistant", content: [ content ] } ]
    }.to_json)
    response
  end

  def classified_items(indices)
    indices.zip([ %w[found status], %w[status] ]).map do |source_index, headings|
      parts = headings.map.with_index do |heading, part_index|
        { part_index: part_index, headings: [ heading ], rewrite: "", ambiguities: [], candidates: [] }
      end
      { source_index: source_index, parts: parts }
    end
  end
end
