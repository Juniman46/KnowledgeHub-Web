class TeamAccessController < ApplicationController
  before_action :no_store
  before_action :require_login
  before_action :require_active_membership
  helper_method :record_list_options, :list_categories

  private

  def record_list_options
    @record_list_options ||= {
      category_id: selected_list_category_id,
      sort: ("title" if params[:sort] == "title")
    }.compact
  end

  def list_categories
    @list_categories ||= Category.order(:id)
  end

  def selected_list_category_id
    value = params[:category_id]
    return unless value.is_a?(String) && value.present?

    list_categories.find { |category| category.id.to_s == value }&.id
  end

  def require_welcome_seen
    redirect_to team_welcome_path(@team) unless @membership.welcome_seen_at?
  end

  def require_active_membership
    @membership = current_user.memberships.active.find_by(team_id: params[:team_id])
    return head :not_found unless @membership

    @team = @membership.team
  end
end
