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
    response = api_response([ 0, 1 ])
    expect(http).to receive(:request).once do |request|
      payload = JSON.parse(request.body, symbolize_names: true)
      expect_api_settings(payload)
      expect_parts_only(payload)
      response
    end

    expect(TextPolisher.generate(texts: sources)).to eq(proposals)
  end

  { "逆順" => [ 1, 0 ], "番号重複" => [ 0, 0 ], "未知の番号" => [ 0, 2 ] }.each do |problem, indices|
    it "件数が合っていても#{problem}の応答を採用しない" do
      expect(http).to receive(:request).and_return(api_response(indices))

      expect { TextPolisher.generate(texts: sources) }.to raise_error(TextPolisher::Error)
    end
  end

  it "出力上限で途中終了した応答は分類が読めても採用しない" do
    response = api_response([ 0, 1 ], status: "incomplete", incomplete_details: { reason: "max_output_tokens" })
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
    expect(http).to receive(:request).and_return(api_response([ 0, 1 ], content: refusal))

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
      model: "gpt-6-luna", store: false, max_output_tokens: 1024, reasoning: { effort: "none" }
    )
    format = payload.dig(:text, :format)
    expect(format).to include(type: "json_schema", strict: true)
    expect_classification_schema(format)
    expect(http.max_retries).to eq(0)
  end

  def expect_classification_schema(format)
    part = format.dig(:schema, :properties, :items, :items, :properties, :parts, :items)
    expect(part).to include(required: %w[part_index headings], additionalProperties: false)
    expect(part.fetch(:properties).keys).to contain_exactly(:part_index, :headings)
  end

  def expect_parts_only(payload)
    expected_parts = [ [ "交換窓口が分かりました。", "部品はまだ交換していません。" ], [ "窓口からの回答を待っています。" ] ]
    expected_sources = expected_parts.map.with_index do |texts, source_index|
      parts = texts.map.with_index { |text, part_index| { part_index: part_index, text: text } }
      { source_index: source_index, parts: parts }
    end
    expect(JSON.parse(payload.fetch(:input), symbolize_names: true)).to eq(expected_sources)
  end

  def api_response(indices, status: "completed", incomplete_details: nil, content: nil)
    content ||= { type: "output_text", text: { items: classified_items(indices) }.to_json }
    response = Net::HTTPOK.new("1.1", "200", "OK")
    allow(response).to receive(:body).and_return({
      status: status, incomplete_details: incomplete_details,
      output: [ { type: "message", role: "assistant", content: [ content ] } ]
    }.to_json)
    response
  end

  def classified_items(indices)
    indices.zip([ %w[found status], %w[status] ]).map do |source_index, headings|
      parts = headings.map.with_index { |heading, part_index| { part_index: part_index, headings: [ heading ] } }
      { source_index: source_index, parts: parts }
    end
  end
end
