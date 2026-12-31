require "rack/files"

class TrialEpilogueVideosController < TeamAccessController
  include TrialConsultationFlow
  include TrialEpilogue

  VIDEO_FILES = { "original" => "narehub-epilogue.mp4", "compact" => "narehub-epilogue-720p.mp4" }.freeze

  before_action :require_welcome_seen

  def show
    return head :not_found unless trial_epilogue_shares && trial_epilogue_discovered?

    filename = VIDEO_FILES[params.fetch(:rendition, "original")]
    return head :not_found unless filename

    status, headers, body = video_response(filename)
    return head :not_found if status == 404

    self.status = status
    response.headers.merge!(headers.except("x-cascade"))
    self.response_body = body
  end

  private

  def video_response(filename)
    # Keep both versions outside the public asset paths and use Rack's byte-range streaming.
    headers = { "accept-ranges" => "bytes", "cross-origin-resource-policy" => "same-origin",
                "x-content-type-options" => "nosniff" }
    files = Rack::Files.new(Rails.root.join("app/media"), headers)
    files.call(request.env.merge("PATH_INFO" => "/#{filename}"))
  end
end
