class RecordPhotosController < TeamAccessController
  def show
    record = @team.records.find(params[:record_id])
    photo = record.photo
    return head :not_found unless photo && photo.id.to_s == params[:id] && photo.image.attached?

    response.set_header("Cache-Control", "private, no-store")
    response.set_header("X-Content-Type-Options", "nosniff")
    send_data photo.image.download, type: photo.image.content_type, disposition: "inline"
  end
end
