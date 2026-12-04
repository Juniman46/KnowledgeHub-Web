require "rails_helper"

RSpec.describe "Application health", type: :request do
  it "serves the health endpoint with a working PostgreSQL connection" do
    expect(ActiveRecord::Base.connection.select_value("SELECT 1")).to eq(1)

    get "/up"

    expect(response).to have_http_status(:ok)
  end
end
