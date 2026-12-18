class OutcomeSignatures
  # Display names need not be unique. Number namesakes in source order,
  # independently of the paragraph's display order. Keep roster IDs private.
  def self.for_versions(versions)
    new(versions.map { |version| [ OutcomeSource.speaker(version), version.entry.author_membership_id ] })
  end

  def initialize(speakers)
    @numbers = Hash.new { |names, name| names[name] = {} }
    speakers.each do |name, member_id|
      ids = @numbers[inline(name)]
      ids[member_id] ||= ids.size + 1
    end
  end

  def speaker(version)
    signature(OutcomeSource.speaker(version), version.entry.author_membership_id)
  end

  def signature(name, member_id)
    name = inline(name)
    ids = @numbers[name]
    return name if ids.empty?
    return "#{name}（記録者）" unless ids.key?(member_id)

    ids.one? ? name : "#{name} #{ids.fetch(member_id)}"
  end

  private

  def inline(name)
    name.gsub(/\R+/, " ").strip
  end
end
