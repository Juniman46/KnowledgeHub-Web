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
      kind: selected_record_kind,
      sort: ("title" if params[:sort] == "title")
    }.compact
  end

  def search_keyword
    cleaned_search_keyword(params[:q])
  end

  def cleaned_search_keyword(term)
    return unless term.is_a?(String) && !term.include?("\0")

    term.gsub(/\A[[:space:]]+|[[:space:]]+\z/, "").presence
  end

  def selected_record_kind
    params[:kind] if @team.trial? && %w[open completed shared].include?(params[:kind])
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
    head :not_found if @team.trial? && @team.trial_owner_id != current_user.id
  end
end
