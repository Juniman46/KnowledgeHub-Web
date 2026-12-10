class ConsultationWithdrawalsController < TeamAccessController
  before_action :require_welcome_seen
  before_action :load_consultation

  def show; end

  def destroy
    if @record.withdraw_consultation!(@membership, confirmation: params[:confirmation])
      redirect_to team_records_path(@team, record_list_options), status: :see_other, notice: "相談を取り下げました。"
    else
      flash.now[:alert] = "相談が更新されたか、確認情報が一致しません。内容を確認してください。"
      render :show, status: :unprocessable_content
    end
  end

  private

  def load_consultation
    @record = @team.records.find(params[:record_id])
    head :not_found unless @record.withdrawable_by?(@membership)
  end
end
