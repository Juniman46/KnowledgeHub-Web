class OutcomeParagraph
  def self.compose(pairs)
    authors_by_text(pairs).chunk { |_text, speakers| speakers.to_a }.map do |names, entries|
      "#{join_passages(entries)}（#{names.join('・')}）"
    end.join
  end

  # Keep the first occurrence of each passage and the order of its speakers.
  def self.authors_by_text(pairs)
    authors = Hash.new { |hash, text| hash[text] = Set.new }
    pairs.each do |text, speaker|
      passage = inline(text)
      authors[passage] << inline(speaker) unless passage.empty?
    end
    authors
  end

  def self.join_passages(entries)
    entries.map(&:first).reduce do |body, text|
      body.end_with?("。", "？", "！", "?", "!", "、") ? "#{body}#{text}" : "#{body} #{text}"
    end
  end

  def self.inline(value)
    value.to_s.gsub(/\R+/, " ").gsub(/\A[[:space:]\uFEFF]+|[[:space:]\uFEFF]+\z/, "")
  end
  private_class_method :authors_by_text, :join_passages, :inline
end
