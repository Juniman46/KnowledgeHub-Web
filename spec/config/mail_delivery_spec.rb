require "rails_helper"
require_relative "../../config/mail_delivery"

RSpec.describe MailDelivery do
  let(:environment) { { "RENDER_EXTERNAL_HOSTNAME" => "narehub-test.onrender.com" } }
  let(:mailer_config) { ActiveSupport::OrderedOptions.new }

  before { stub_const("MailDelivery::ENV", environment) }

  describe ".production" do
    it "配信設定がなくてもRenderのホスト名で認証と再設定のHTTPSリンクを生成する" do
      previous_options = AccountMailer.default_url_options
      described_class.production(mailer_config)
      expect(mailer_config.perform_deliveries).to be(false)
      AccountMailer.default_url_options = mailer_config.default_url_options

      confirmation = AccountMailer.email_confirmation("yui@example.test", "confirmation-token")
      reset = AccountMailer.password_reset("yui@example.test", "reset-token")
      base_url = "https://narehub-test.onrender.com"
      expect(confirmation.body.decoded).to include("#{base_url}/email_confirmation?token=confirmation-token")
      expect(reset.body.decoded).to include("#{base_url}/password_reset/edit?token=reset-token")
    ensure
      AccountMailer.default_url_options = previous_options
    end

    it "APP_HOSTを設定した場合はRenderのホスト名より優先する" do
      environment["APP_HOST"] = "app.example.test"
      described_class.production(mailer_config)
      expect(mailer_config.default_url_options).to eq(host: "app.example.test", protocol: "https")
    end

    it "SMTPが設定されている場合は配信元、接続先、認証設定を維持する" do
      environment.merge!("APP_HOST" => "app.example.test", "MAILER_FROM" => "from@example.test",
                         "SMTP_ADDRESS" => "smtp.example.test", "SMTP_PORT" => "2525",
                         "SMTP_USERNAME" => "smtp-user", "SMTP_PASSWORD" => "test-credential")
      described_class.production(mailer_config)
      expect(mailer_config.default_options).to eq(from: "from@example.test")
      expect(mailer_config.smtp_settings).to include(address: "smtp.example.test", port: 2525,
                                                     user_name: "smtp-user", password: "test-credential",
                                                     authentication: :plain, enable_starttls: true)
    end
  end
end
