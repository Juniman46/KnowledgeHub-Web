class TeamAccessController < ApplicationController
  before_action :no_store
  before_action :require_login
  before_action :require_active_membership
  helper_method :record_list_options, :list_categories

  private

  def record_list_options
    @record_list_options ||= {
      category_id: selected_list_category_id,
      q: search_keyword,
      sort: ("title" if params[:sort] == "title")
    }.compact
  end

  def search_keyword
    term = params[:q]
    return unless term.is_a?(String) && !term.include?("\0")

    term.gsub(/\A[[:space:]]+|[[:space:]]+\z/, "").presence
  end

  def list_categories
    @list_categories ||= Category.visible_to(@team.id).order(:id)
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
