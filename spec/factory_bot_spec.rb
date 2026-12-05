require "rails_helper"

RSpec.describe "FactoryBot integration" do
  it "builds sample data with unique values and attribute overrides" do
    first = build(:sample_payload)
    second = build(:sample_payload, label: "別のサンプル")

    expect(first).to be_a(Hash)
    expect(first).to include(label: "FactoryBot動作確認")
    expect(second).to include(label: "別のサンプル")
    expect(first.fetch(:email)).to match(/\Asample\d+@example\.test\z/)
    expect(second.fetch(:email)).not_to eq(first.fetch(:email))
  end
end
