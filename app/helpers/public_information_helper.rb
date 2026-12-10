module PublicInformationHelper
  def public_operator_name
    "ナレハブの運営者"
  end

  def public_link_options
    origin = params[:from] if %w[login registration].include?(params[:from])
    via = "sitemap" if params[:via] == "sitemap"
    { from: origin, via: via }.compact
  end

  def public_return_link
    origin = public_link_options[:from]
    if action_name != "sitemap" && (origin.nil? || public_link_options[:via])
      return link_to "サイトマップに戻る", sitemap_path(public_link_options.except(:via))
    end

    case origin
    when "login" then link_to "ログインに戻る", new_session_path
    when "registration" then link_to "新規登録に戻る", new_registration_path
    else link_to "トップに戻る", root_path
    end
  end
end
