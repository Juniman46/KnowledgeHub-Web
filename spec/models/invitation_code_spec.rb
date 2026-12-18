require "rails_helper"

RSpec.describe InvitationCode, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  let(:user) { create(:user, email_verified_at: Time.current) }
  let(:code) { described_class.issue!(user) }
  let(:qr) { described_class.issue!(user, kind: "qr") }

  it "メール未確認の人には発行できず、確認状態が変わった場合も照合できない" do
    expect(described_class.issue!(create(:user))).to be_nil
    value = code.value
    user.update!(email_verified_at: nil)
    expect(described_class.locate(value)).to be_nil
  end

  it "IDとQRの原文を保存せず、別の端末でも同じ値を復元する" do
    expect(code.value).to match(/\AKH(?:-[A-HJ-NP-Z2-9]{4}){3}\z/)
    expect(qr.value).to match(/\AKHQ-[a-f0-9]{32}\z/)
    [ code, qr ].each do |record|
      expect(record.attributes.values).not_to include(record.value)
      expect(record.token_digest).to eq(Digest::SHA256.hexdigest(record.value))
      expect(described_class.issue!(User.find(user.id), kind: record.kind).value).to eq(record.value)
      expect(described_class.locate(record.value)).to eq(record)
    end
    expect(described_class.where(user:).count).to eq(2)
  end

  it "IDには半角と全角、小文字、空白、ハイフンの揺れを許容する" do
    id = code.value
    expect(described_class.locate(id.downcase.delete("-"))).to eq(code)
    expect(described_class.locate(id.tr("-", " "))).to eq(code)
    expect(described_class.locate(id.tr("A-Z0-9-", "Ａ-Ｚ０-９－"))).to eq(code)
  end

  it "不正な入力、保存されたダイジェスト、別の用途のトークンを拒否する" do
    invalid = [ nil, [], {}, code.token_digest, code.nonce, "KHQ-#{code.token_digest}", "x" * 81, "KH-0000-0000-0000" ]
    invalid.each do |input|
      expect(described_class.locate(input)).to be_nil
    end
  end

  it "QRは10分で失効し、IDの期限を延長しない" do
    freeze_time do
      expect(code.expires_at).to eq(24.hours.from_now)
      expect(qr.expires_at).to eq(10.minutes.from_now)
      travel_to(qr.expires_at)
      expect(described_class.locate(qr.value)).to be_nil
      expect(described_class.issue!(user, kind: "qr").id).not_to eq(qr.id)
      expect(described_class.locate(code.value)).to eq(code)
      travel_to(code.expires_at)
      expect(described_class.locate(code.value)).to be_nil
      expect(described_class.issue!(user).id).not_to eq(code.id)
    end
  end

  it "手動での再発行は指定した種類と利用者の旧コードだけを無効にする" do
    old = code.value
    intact = qr.value
    other = described_class.issue!(create(:user, email_verified_at: Time.current))
    replacement = described_class.issue!(user, regenerate: true)
    expect(replacement.value).not_to eq(old)
    expect(described_class.locate(old)).to be_nil
    expect(described_class.locate(intact)).to eq(qr)
    expect(described_class.locate(other.value)).to eq(other)
  end
end
