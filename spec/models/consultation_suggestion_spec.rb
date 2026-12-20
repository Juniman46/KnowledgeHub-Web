require "rails_helper"
require "net/http"

RSpec.describe ConsultationSuggestion do
  let(:team) { Team.create!(name: "架空のスタジオ") }
  let(:membership) { team.memberships.create!(user: create(:user), role: "member", joined_at: Time.current) }
  let(:body) { "3番のリフォーマーで異音がします。スプリングかも。どうしたらええ？" }
  let(:proposal) { { title: "3番のリフォーマーの異音", body: body.sub("。", "。\n") } }
  let(:http) { instance_spy(Net::HTTP) }

  before do
    allow(Net::HTTP).to receive(:new).with("api.openai.com", 443, nil).and_return(http)
  end

  def suggest(title = "")
    described_class.call(membership: membership, title: title, body: body)
  end

  it "接続不可でも一覧の表題を補い、原文で相談を続けられる" do
    expect(suggest).to include(title: "3番のリフォーマーで異音がしま…", body: body, ai: false)
    expect(suggest("自分で書いた表題")).to include(title: "自分で書いた表題", body: body, ai: false)
    expect(http).not_to have_received(:request)
  end

  it "自動の表題は冒頭の短い一節にし、絵文字の途中で区切らない" do
    expect(described_class.local_title("3番のリフォーマーなんやけど、また異音がする")).to eq("3番のリフォーマー")
    title = "#{'あ' * 14}🏋️‍♀️"
    expect(described_class.local_title("#{title}次")).to eq("#{title}…")
  end

  it "本文冒頭から表題を補う場合も質問を断定に変えない" do
    expect(described_class.local_title("交換した？ 前回の担当は誰？")).to eq("交換した？")
    expect(described_class.local_title("3番のリフォーマーのスプリングを交換した？")).to end_with("…？")
  end

  context "外部送信を許可したチーム" do
    before do
      allow(Rails.env).to receive(:production?).and_return(true)
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with("TEXT_POLISHER_OPENAI_ENABLED").and_return("1")
      allow(ENV).to receive(:[]).with("OPENAI_API_KEY").and_return("fake-key")
      allow(ENV).to receive(:[]).with("TEXT_POLISHER_ALLOWED_TEAM_IDS").and_return(team.id.to_s)
      allow(TextPolisher::PolishingPrompt).to receive(:draft).and_return("テスト")
      allow(TextPolisher::DailyQuota).to receive(:reserve!)
    end

    it "本文だけを1回送り、構造化された表題と本文を未保存で返す" do
      expect(TextPolisher::DailyQuota).to receive(:reserve!).with(user_id: membership.user_id).once.ordered
      expect(http).to receive(:request).once.ordered do |request|
        payload = JSON.parse(request.body, symbolize_names: true)
        expect(JSON.parse(payload.fetch(:input))).to eq("body" => body)
        expect(payload.dig(:text, :format)).to include(name: "consultation_draft", strict: true)
        expect(payload.fetch(:store)).to be(false)
        response(proposal)
      end

      expect { expect(suggest).to eq(proposal.merge(ai: true, notice: nil)) }.not_to change(Record, :count)
    end

    it "普段の言葉と不確かさを保ったまま、擬音を手がかりに表題を作れる" do
      source = "3番のリフォーマーなんやけど、なんかまたカタンって音がしてて、スプリングのあたりからやと思うんやけど、こういう時って前と同じ業者さんに連絡したらええんやったっけ？🤔"
      text = "3番のリフォーマー、また「カタン」って音がするんよね。スプリングのあたりからやと思うんやけど、前と同じ業者さんに連絡したらええかな？🤔"
      draft = { title: "3番のリフォーマーでまた異音", body: text }
      expect(http).to receive(:request).once.and_return(response(draft))

      result = described_class.call(membership: membership, title: "", body: source)
      expect(result).to eq(draft.merge(ai: true, notice: nil))
    end

    context "交換の記憶が曖昧な相談" do
      let(:body) { "前にスプリングを交換したはずなんやけど、異音がします。点検を頼めますか？" }

      it "推測を保った掲載案と中立的な表題を採用できる" do
        draft = { title: "スプリングの異音", body: body.sub("なんやけど、", "ですが、\n") }
        expect(http).to receive(:request).once.and_return(response(draft))
        expect(suggest).to eq(draft.merge(ai: true, notice: nil))
      end

      it "本文が正確でも表題だけが断定に変われば原文に戻す" do
        expect(http).to receive(:request).once.and_return(response(title: "スプリングを交換した", body: body))
        expect(suggest).to include(body: body, ai: false)
      end

      it "記憶を断定したり別の事実に推測を移したりしたら、手入力の表題と本文を保持する" do
        texts = [ "前にスプリングを交換しました。異音がします。点検を頼めますか？",
                  "前にスプリングを交換した。異音がするはずです。点検を頼めますか？" ]
        texts.each do |text|
          expect(http).to receive(:request).once.and_return(response(title: "スプリングの異音", body: text))
          expect(suggest("私の表題")).to include(title: "私の表題", body: body, ai: false)
        end
      end
    end

    {
      "スプリングを交換したと聞いた。" => "スプリングを交換した。",
      "スプリングの交換は推測です。" => "スプリングの交換です。",
      "スプリングを交換しましたか。" => "スプリングを交換しました。",
      "スプリングを交換したかどうか不明です。" => "スプリングを交換した。"
    }.each do |source, assertion|
      it "「#{source}」を断定した掲載案を破棄する" do
        expect(http).to receive(:request).once.and_return(response(title: "スプリング", body: assertion))
        result = described_class.call(membership: membership, title: "", body: source)
        expect(result).to include(body: source, ai: false)
      end
    end

    it "作業の否定を落とした表題だけを提案されても採用しない" do
      source = "スプリングは交換済みではありません。"
      expect(http).to receive(:request).once.and_return(response(title: "スプリングは交換済み", body: source))
      expect(described_class.call(membership: membership, title: "", body: source)).to include(ai: false, body: source)
    end

    it "手入力した表題は送信も置き換えもしない" do
      expect(http).to receive(:request).once do |request|
        expect(request.body).not_to include("非公開の表題")
        response(proposal)
      end
      expect(suggest("非公開の表題")).to include(title: "非公開の表題", body: proposal[:body], ai: true)
    end

    it "画面表示時に無効だった場合は送信せず、障害の案内も付けない" do
      result = described_class.call(membership: membership, title: "", body: body, allow_ai: false)
      expect(result).to include(body: body, ai: false, notice: nil)
      expect(TextPolisher::DailyQuota).not_to have_received(:reserve!)
      expect(http).not_to have_received(:request)
    end

    it "体験チームは設定済みでも送信せず利用枠も消費しない" do
      team.update!(trial_owner: membership.user)
      expect(suggest).to include(body: body, ai: false)
      expect(TextPolisher::DailyQuota).not_to have_received(:reserve!)
      expect(http).not_to have_received(:request)
    end

    it "専用設定が消えた場合や原文が上限を超えた場合は送信前に止める" do
      allow(TextPolisher::PolishingPrompt).to receive(:draft).and_return("テスト", nil)
      expect(suggest).to include(body: body, ai: false)
      allow(TextPolisher::PolishingPrompt).to receive(:draft).and_return("テスト")
      allow(TextPolisher::Settings).to receive(:max_input_characters).and_return(3)
      expect(suggest).to include(body: body, notice: include("3文字"))
      expect(TextPolisher::DailyQuota).not_to have_received(:reserve!)
      expect(http).not_to have_received(:request)
    end

    it "日次上限に達したら原文と手入力の表題を保つ" do
      allow(TextPolisher::DailyQuota).to receive(:reserve!).and_raise(TextPolisher::DailyLimitExceeded)
      expect(suggest("表題")).to include(title: "表題", body: body, notice: include("本日の利用上限"))
      expect(http).not_to have_received(:request)
    end

    it "枠の確保中に脱退した場合、キャッシュした所属で送信しない" do
      allow(TextPolisher::DailyQuota).to receive(:reserve!) { Membership.find(membership.id).update!(left_at: Time.current) }
      expect(suggest).to include(body: body, ai: false)
      expect(http).not_to have_received(:request)
    end

    it "応答の不備や事実・推測・質問の改変を検知したら、そのままの原文を返す" do
      invalid = [
        proposal.except(:title), proposal.merge(extra: true), proposal.merge(title: "破損による故障"),
        proposal.merge(body: body.sub("3番", "4番")), proposal.merge(body: body.sub("かも", "です")),
        proposal.merge(body: body.sub("？", "。")), proposal.merge(body: "#{body}部品を交換しました。"),
        proposal.merge(title: "4番の異音"), proposal.merge(title: "<b>異音</b>"), proposal.merge(body: "<b>#{body}</b>")
      ]
      allow(http).to receive(:request).and_return(*invalid.map { |item| response(item) })
      invalid.size.times { expect(suggest).to include(body: body, ai: false) }
      expect(http).to have_received(:request).exactly(invalid.size).times
    end

    it "通信失敗を再試行せず、内部のエラーを案内に載せない" do
      expect(http).to receive(:request).once.and_raise(Timeout::Error, "非公開")
      expect(suggest).to include(body: body, ai: false, notice: TextPolisher::Timeout::MESSAGE)
    end
  end

  def response(data)
    result = Net::HTTPOK.new("1.1", "200", "OK")
    content = [ { type: "output_text", text: data.to_json } ]
    message = { type: "message", role: "assistant", content: content }
    allow(result).to receive(:body).and_return({ status: "completed", output: [ message ] }.to_json)
    result
  end
end
