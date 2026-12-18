class TextPolisher
  module PolishingPrompt
    MAX_BYTES = 64 * 1024
    private_constant :MAX_BYTES

    # Select only a known runtime file. Never read a path from request data.
    def self.read(consultation:)
      directory = Rails.configuration.x.text_polisher_prompt_directory
      return unless directory

      filename = consultation ? "consultation_v1.txt" : "direct_share_v1.txt"
      decode(directory.join(filename).binread(MAX_BYTES + 1))
    rescue SystemCallError, IOError
      nil
    end

    def self.decode(text)
      return if text.nil? || text.bytesize > MAX_BYTES

      text.force_encoding(Encoding::UTF_8)
      text if text.valid_encoding? && !text.include?("\0") && text.present?
    end
    private_class_method :decode
  end
end
