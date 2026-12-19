module PolishingReview
  private

  def require_polishable_team
    head :not_found if @team.trial?
  end

  def render_questions(status: :ok)
    @review_token ||= @review.sign(review_context)
    @answers ||= {}
    @supplements ||= {}
    @speakers = review_speakers
    render "records/polishing_review", status: status
  end

  def resolved_texts
    @review_token = params[:review_token]
    @review = TextPolisher::Review.restore(@review_token, review_context)
    return @review.texts if params[:skip_questions] == "1"

    @answers = review_choices(:answers)
    @supplements = review_choices(:supplements)
    @review.resolve(@answers, @supplements)
  rescue TextPolisher::Review::InvalidAnswer
    flash.now[:alert] = "各項目を選んでください。入力する場合は個人情報を含めず、30文字以内で記入してください。"
    render_questions(status: :unprocessable_content)
    nil
  end

  def review_choices(field)
    choices = params[field]
    return {} unless choices.is_a?(ActionController::Parameters)

    choices.each_pair.select { |_, value| value.is_a?(String) }.to_h
  end
end
