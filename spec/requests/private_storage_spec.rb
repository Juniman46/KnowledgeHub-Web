require "rails_helper"
require "base64"
require "stringio"

RSpec.describe "相談写真向けのストレージ", type: :request do
  let(:filename) { "storage-check.png" }
  let(:image) do
    Base64.strict_decode64(
      "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGOwL5sJAAJGAU8Cs1o1AAAAAElFTkSuQmCC"
    )
  end
  let!(:blob) { ActiveStorage::Blob.create_and_upload!(io: StringIO.new(image), filename: filename) }

  after { blob.purge }

  it "サーバー側のActive StorageからDiskへ保存して読み出せる" do
    expect(blob.service).to be_a(ActiveStorage::Service::DiskService)
    expect(blob.reload.download).to eq(image)
  end

  it "有効な署名付きIDでも既定の元画像URLでは読み出せない" do
    %w[blobs blobs/redirect blobs/proxy].each do |route|
      get "/rails/active_storage/#{route}/#{blob.signed_id}/#{filename}"

      expect(response).to have_http_status(:not_found)
    end
  end

  it "署名付きIDと画像変換キーがあっても既定の画像変換URLでは読み出せない" do
    variation_key = ActiveStorage::Variation.encode(resize_to_limit: [ 12, 12 ])
    %w[representations representations/redirect representations/proxy].each do |route|
      get "/rails/active_storage/#{route}/#{blob.signed_id}/#{variation_key}/#{filename}"

      expect(response).to have_http_status(:not_found)
    end
  end

  it "既定のDisk配信や直接アップロードのルートを登録しない" do
    controllers = Rails.application.routes.routes.filter_map { |route| route.defaults[:controller] }
    expect(controllers.grep(%r{\Aactive_storage/})).to be_empty
  end
end
