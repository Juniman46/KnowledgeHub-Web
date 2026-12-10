class OutcomeSource < ApplicationRecord
  extend OutcomeSourceSelection

  class InvalidSelection < StandardError; end

  belongs_to :outcome, class_name: "RecordEntry"
  belongs_to :source_version, class_name: "EntryVersion"

  def self.capture!(outcome, ids, adopted_texts:)
    raise InvalidSelection unless outcome.record.consultation? && ids.size == adopted_texts.size
    raise InvalidSelection unless adopted_texts.all? { |text| text.is_a?(String) && text.present? }

    capture_once!(outcome, ids, adopted_texts) { select_versions(outcome.record, ids) }
  end

  def self.capture_direct!(outcome, original)
    record = outcome.record
    raise InvalidSelection unless record.origin == "direct_share" && original.version_no == 1
    raise InvalidSelection unless original.entry == record.original_entry

    capture_once!(outcome, [ original.id ], [ nil ]) { [ original ] }
  end

  def self.matches?(outcome, ids, adopted_texts:)
    ids.size == adopted_texts.size && stored_sources(outcome) == ids.zip(adopted_texts)
  end

  def self.stored_sources(outcome)
    where(outcome: outcome).order(:position).pluck(:source_version_id, :adopted_text)
  end

  def self.capture_once!(outcome, ids, texts)
    raise InvalidSelection unless outcome.kind == "outcome"

    outcome.with_lock do
      stored = stored_sources(outcome)
      next if stored == ids.zip(texts)

      versions = yield
      raise InvalidSelection unless stored.empty? && versions.map(&:id) == ids

      store_versions!(outcome, versions, texts)
    end
  end

  def self.store_versions!(outcome, versions, texts)
    versions.each_with_index do |version, index|
      create!(outcome: outcome, source_version: version, position: index,
              speaker_name: speaker(version), adopted_text: texts.fetch(index))
    end
  end
  private_class_method :stored_sources, :capture_once!, :store_versions!
end
