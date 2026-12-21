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
      find_record: trial_search_record&.id,
      trial_result: ("1" if trial_result_context?(trial_search_record)),
      kind: selected_record_kind,
      sort: ("title" if params[:sort] == "title")
    }.compact
  end

  def search_keyword
    cleaned_search_keyword(params[:q])
  end

  def trial_search_record
    return @trial_search_record if defined?(@trial_search_record)

    @trial_search_record = trial_owned_consultation(params[:find_record], status: "completed") unless params.key?(:q)
  end

  def trial_result_context?(record)
    params[:trial_result] == "1" && record && session[:trial_practice_searched_record_id] == record.id
  end

  def remember_trial_practice_discovery(record)
    id = record.id.to_s
    discoveries = trial_practice_discoveries
    return if discoveries.include?(id)

    cookies.encrypted[:trial_practice_discovery] = {
      value: (discoveries << id).last(12), expires: 1.year.from_now, httponly: true, secure: request.ssl?
    }
  end

  def trial_practice_discoveries
    Array(cookies.encrypted[:trial_practice_discovery])
  end

  def trial_owned_consultation(id, status: %w[open completed])
    return unless @team.trial? && id.is_a?(String) && id.match?(/\A\d+\z/)

    @team.records.find_by(id: id, origin: "consultation", status: status, opened_by_membership_id: @membership.id)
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
