class RecordPhotosController < TeamAccessController
  def show
    image = record_photo.image
    return head :not_found unless image.attached?

    response.set_header("Cache-Control", "private, no-store")
    response.set_header("X-Content-Type-Options", "nosniff")
    send_data image.download, type: image.content_type, disposition: "inline"
  end

  private

  def record_photo
    Photo.joins(:record).merge(@team.records).find_by!(record_id: params[:record_id], id: params[:id])
  end
end
