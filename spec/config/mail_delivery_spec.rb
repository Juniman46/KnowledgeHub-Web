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

    context "ResendのAPIキーが設定されている場合" do
      let(:recipient) { "yui@example.test" }
      let(:sender) { "accounts@example.test" }
      let(:base_url) { "https://narehub-test.onrender.com" }

      before do
        environment.merge!("RESEND_API_KEY" => "test-resend-key", "MAILER_FROM" => sender,
                           "SMTP_ADDRESS" => "smtp.example.test")
      end

      around do |example|
        previous_key = Resend.api_key
        previous_options = AccountMailer.default_url_options
        previous_defaults = AccountMailer.default_params
        previous_method = AccountMailer.delivery_method
        previous_deliveries = AccountMailer.perform_deliveries
        example.run
      ensure
        Resend.api_key = previous_key
        AccountMailer.default_url_options = previous_options
        AccountMailer.default_params = previous_defaults
        AccountMailer.delivery_method = previous_method
        AccountMailer.perform_deliveries = previous_deliveries
      end

      it "SMTPよりResendを優先し、認証と再設定の宛先・送信元・本文をHTTPS配信に渡す" do
        described_class.production(AccountMailer)
        expect(AccountMailer.delivery_method).to eq(:resend)
        expect(Resend.api_key).to eq("test-resend-key")
        allow(Resend::Emails).to receive(:send).and_return(id: "test-delivery")

        AccountMailer.email_confirmation(recipient, "confirmation-token").deliver_now
        AccountMailer.password_reset(recipient, "reset-token").deliver_now

        expect(Resend::Emails).to have_received(:send).with(
          hash_including(from: sender, to: [ recipient ], subject: "ナレハブのメールアドレスを確認してください",
                         text: a_string_including("#{base_url}/email_confirmation?token=confirmation-token")),
          options: {}
        ).once
        expect(Resend::Emails).to have_received(:send).with(
          hash_including(from: sender, to: [ recipient ], subject: "ナレハブのパスワード再設定",
                         text: a_string_including("#{base_url}/password_reset/edit?token=reset-token")),
          options: {}
        ).once
      end

      it "配信元が未設定なら起動時に不足している設定を知らせる" do
        environment.delete("MAILER_FROM")
        expect { described_class.production(mailer_config) }.to raise_error(KeyError, /MAILER_FROM/)
        environment["MAILER_FROM"] = " "
        expect { described_class.production(mailer_config) }.to raise_error(KeyError, /MAILER_FROM/)
      end
    end
  end
end
