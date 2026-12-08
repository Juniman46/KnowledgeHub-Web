module MailDelivery
  def self.development(mailer)
    mailer.raise_delivery_errors = true
    mailer.delivery_method = :smtp
    mailer.smtp_settings = { address: ENV.fetch("MAILPIT_HOST", "localhost"), port: 1025 }
    mailer.perform_caching = false
    mailer.default_url_options = { host: "localhost", port: Integer(ENV.fetch("WEB_PORT", "3000")) }
  end

  def self.production(mailer)
    host = ENV["APP_HOST"].presence || ENV["RENDER_EXTERNAL_HOSTNAME"].presence
    mailer.default_url_options = { host: host, protocol: "https" } if host

    transport = production_transport(mailer)
    mailer.perform_deliveries = transport.present?
    return unless transport

    raise ArgumentError, "Set APP_HOST to the public hostname for account emails" unless host

    sender = ENV["MAILER_FROM"].presence || raise(KeyError, "Set MAILER_FROM to the sender address")
    mailer.delivery_method = transport
    mailer.default_options = { from: sender }
  end

  def self.production_transport(mailer)
    if ENV["RESEND_API_KEY"].present?
      Resend.api_key = ENV.fetch("RESEND_API_KEY")
      :resend
    elsif ENV["SMTP_ADDRESS"].present?
      mailer.smtp_settings = production_smtp_settings
      :smtp
    end
  end

  def self.production_smtp_settings
    {
      address: ENV.fetch("SMTP_ADDRESS"),
      port: Integer(ENV.fetch("SMTP_PORT", "587")),
      user_name: ENV.fetch("SMTP_USERNAME"),
      password: ENV.fetch("SMTP_PASSWORD"),
      authentication: :plain,
      enable_starttls: true
    }
  end
  private_class_method :production_transport, :production_smtp_settings
end
