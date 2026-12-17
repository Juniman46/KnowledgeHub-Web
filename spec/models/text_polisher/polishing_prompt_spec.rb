require "rails_helper"
require "tmpdir"

RSpec.describe TextPolisher::PolishingPrompt do
  around do |example|
    Dir.mktmpdir do |path|
      @directory = Pathname.new(path)
      example.run
    end
  end

  before do
    allow(Rails.configuration.x).to receive(:text_polisher_prompt_directory).and_return(@directory)
  end

  it "読み込んだ文の改行や末尾をそのまま保ち、再設定・削除も反映する" do
    path = @directory.join("direct_share_v1.txt")
    first = "ダミーの設定です。\n二行目です。\n"
    path.write(first)
    expect(described_class.read(consultation: false)).to eq(first)
    expect(described_class.read(consultation: true)).to be_nil
    path.write("更新後")
    expect(described_class.read(consultation: false)).to eq("更新後")
    path.delete
    expect(described_class.read(consultation: false)).to be_nil
  end

  it "空・空白・不正な文字・大きすぎる設定や読めないファイルを使わない" do
    path = @directory.join("consultation_v1.txt")
    [ "", "　\n", "dummy\0", "\xFF".b, "x" * 65_537 ].each do |data|
      path.binwrite(data)
      expect(described_class.read(consultation: true)).to be_nil
    end
    path.delete
    path.mkdir
    expect(described_class.read(consultation: true)).to be_nil
  end

  it "表示後に設定が失われても、HTTPや利用枠確保の前に停止する" do
    path = @directory.join("direct_share_v1.txt")
    path.write("テスト")
    before_send = spy("before_send")
    provider = TextPolisher::OpenAiResponses.new(api_key: "fake", before_send: before_send)
    path.delete
    expect(Net::HTTP).not_to receive(:new)
    expect { provider.call(texts: [ "テスト" ]) }.to raise_error(TextPolisher::Unavailable)
    expect(before_send).not_to have_received(:call)
  end
end
