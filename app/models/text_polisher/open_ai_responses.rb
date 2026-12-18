require "json"
require "net/http"

class TextPolisher
  class OpenAiResponses
    ENDPOINT = URI("https://api.openai.com/v1/responses").freeze
    MODEL = "gpt-6-luna".freeze
    MAX_OUTPUT_TOKENS = 4096
    REQUEST_TIMEOUT = 15
    FORMAT = {
      type: "json_schema",
      name: "section_plan",
      strict: true,
      schema: {
        type: "object",
        properties: {
          items: {
            type: "array",
            items: {
              type: "object",
              properties: {
                source_index: { type: "integer" },
                parts: {
                  type: "array",
                  items: {
                    type: "object",
                    properties: {
                      part_index: { type: "integer" },
                      headings: { type: "array", items: { type: "string", enum: SectionPlan::LABELS.keys } },
                      rewrite: { type: "string" },
                      ambiguities: { type: "array", items: { type: "string", enum: SectionPlan::AMBIGUITIES } },
                      candidates: {
                        type: "array", maxItems: SectionPlan::MAX_CANDIDATES,
                        items: { type: "string", maxLength: SectionPlan::MAX_CANDIDATE_LENGTH }
                      }
                    },
                    required: %w[part_index headings rewrite ambiguities candidates],
                    additionalProperties: false
                  }
                }
              },
              required: %w[source_index parts],
              additionalProperties: false
            }
          }
        },
        required: %w[items],
        additionalProperties: false
      }
    }.freeze
    private_constant :ENDPOINT, :MODEL, :MAX_OUTPUT_TOKENS, :REQUEST_TIMEOUT, :FORMAT

    def initialize(api_key:, before_send: nil, consultation: nil)
      @consultation = consultation
      @api_key = api_key
      @before_send = before_send
    end

    def call(texts:)
      response = request(SectionPlan.sources(texts))
      raise QuotaExceeded if response.code == "429"
      raise ConnectionFailed unless response.is_a?(Net::HTTPSuccess)

      read_plan(output_text(response.body))
    rescue OpenSSL::SSL::SSLError, Net::ProtocolError, Net::HTTPBadResponse, Net::HTTPHeaderSyntaxError
      raise ConnectionFailed, cause: nil
    rescue JSON::ParserError
      raise Error, cause: nil
    end

    private

    def request(sources)
      post = Net::HTTP::Post.new(ENDPOINT)
      post["Authorization"] = "Bearer #{@api_key}"
      post["Content-Type"] = "application/json"
      post.body = request_body(sources)
      http = http_client
      @before_send&.call
      ::Timeout.timeout(REQUEST_TIMEOUT) { http.request(post) }
    end

    def request_body(sources)
      payload = ConsultationPrompt.payload(@consultation, sources, FORMAT)
      JSON.generate(
        **payload, model: MODEL, store: false, reasoning: { effort: "none" }, max_output_tokens: MAX_OUTPUT_TOKENS
      )
    end

    def http_client
      Net::HTTP.new(ENDPOINT.host, ENDPOINT.port, nil).tap do |http|
        http.use_ssl = true
        http.open_timeout = 3
        http.read_timeout = 10
        http.write_timeout = 3
        http.max_retries = 0
      end
    end

    def output_text(body)
      response = JSON.parse(body.to_s, symbolize_names: true)
      raise Error unless response in { status: "completed", output: Array => output }

      messages = output.select { |item| item in { type: "message" } }
      if messages in [ { role: "assistant", content: [ { type: "output_text", text: String => text } ] } ]
        return text
      end

      raise Error
    end

    def read_plan(text)
      output = JSON.parse(text, symbolize_names: true)
      raise Error unless output in { items: Array => items, **nil }

      SectionPlan.new(items, summary: @consultation.present?)
    end
  end
end
