class TextPolisher
  module ConsultationPrompt
    def self.payload(consultation, sources, schema)
      instructions = PolishingPrompt.read(consultation: consultation.present?)
      raise Unavailable unless instructions

      input = consultation ? consultation.input(sources) : sources
      response_format = consultation ? format(schema) : schema
      { instructions: instructions, input: JSON.generate(input), text: { format: response_format } }
    end

    def self.format(base)
      format = base.deep_dup
      part = format.dig(:schema, :properties, :items, :items, :properties, :parts, :items)
      part.dig(:properties, :headings, :items, :enum) << "omit"
      format
    end
  end
end
