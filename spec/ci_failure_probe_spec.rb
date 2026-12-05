require "rails_helper"

RSpec.describe "Issue #34 CI failure detection" do
  it "fails intentionally to verify the RSpec check" do
    expect(1).to eq(2)
  end
end
