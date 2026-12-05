module MailDelivery
  def self.development(mailer)
    mailer.raise_delivery_errors = true
    mailer.delivery_method = :smtp
    mailer.smtp_settings = { address: ENV.fetch("MAILPIT_HOST", "localhost"), port: 1025 }
    mailer.perform_caching = false
    mailer.default_url_options = { host: "localhost", port: Integer(ENV.fetch("WEB_PORT", "3000")) }
  end

  def self.production(mailer)
    unless ENV["SMTP_ADDRESS"].present?
      mailer.perform_deliveries = false
      return
    end

    mailer.default_url_options = { host: ENV.fetch("APP_HOST"), protocol: "https" }
    mailer.smtp_settings = production_smtp_settings
    mailer.default_options = { from: ENV.fetch("MAILER_FROM") }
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
  private_class_method :production_smtp_settings
end
