class RecordPhotosController < TeamAccessController
  before_action :load_photo
  before_action :require_author, only: %i[removal destroy]
  rescue_from ActiveStorage::FileNotFoundError, with: -> { head :not_found }

  def show
    send_image(@photo.image)
  end

  def thumbnail
    send_image(@photo.image.variant(:thumbnail).processed)
  end

  def removal
    @confirmation = @photo.signed_id(purpose: removal_purpose)
  end

  def destroy
    return invalid_confirmation unless Photo.find_signed(params[:confirmation].to_s, purpose: removal_purpose) == @photo

    @membership.with_lock do
      raise ActiveRecord::RecordNotFound if @membership.left_at?

      @photo.lock!.destroy!
    end
    redirect_to team_record_path(@team, @record, sort: @sort), status: :see_other, notice: "写真を外しました。"
  end

  private

  def load_photo
    @record = @team.records.find(params[:record_id])
    @photo = Photo.find_by!(record: @record, id: params[:id])
    @sort = "title" if params[:sort] == "title"
    head :not_found unless @photo.image.attached?
  end

  def require_author
    head :not_found unless @record.opened_by_membership_id == @membership.id
  end

  def removal_purpose
    "removal-by-#{@membership.id}"
  end

  def invalid_confirmation
    @confirmation = @photo.signed_id(purpose: removal_purpose)
    flash.now[:alert] = "対象の写真をもう一度確認してください。"
    render :removal, status: :unprocessable_content
  end

  def send_image(image)
    response.set_header("Cache-Control", "private, no-store")
    response.set_header("X-Content-Type-Options", "nosniff")
    send_data image.download, type: image.content_type, disposition: "inline"
  end
end
