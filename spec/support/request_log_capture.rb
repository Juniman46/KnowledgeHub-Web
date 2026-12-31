require "stringio"

module RequestLogCapture
  def capture_request_logs(output = StringIO.new)
    logger = Rails.logger
    previous_sinks = logger.broadcasts.dup
    capture = ActiveSupport::Logger.new(output, level: :debug)
    # Keep even an unmasked synthetic regression out of persistent log files.
    previous_sinks.each { |sink| logger.stop_broadcasting_to(sink) }
    logger.broadcast_to(capture)
    yield
    output.string
  ensure
    logger.stop_broadcasting_to(capture)
    logger.broadcast_to(*previous_sinks)
  end
end

RSpec.configure do |config|
  config.include RequestLogCapture, type: :request
end
