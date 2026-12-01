# frozen_string_literal: true

require "json"

module SlackTidy
  module LLM
    class Error < SlackTidy::Error; end
    class Unavailable < Error; end
    class InvalidResponse < Error; end

    Usage = Struct.new(:input_tokens, :output_tokens, :calls, keyword_init: true) do
      def add(input, output)
        self.input_tokens += input.to_i
        self.output_tokens += output.to_i
        self.calls += 1
      end
    end

    # Rough estimate used before running: characters / 4.
    def self.estimate_tokens(text)
      (text.to_s.length / 4.0).ceil
    end

    # Base class. Subclasses implement #request(tier:, system:, messages:, max_tokens:) and return
    # [text, {input_tokens:, output_tokens:}].
    class Client
      attr_reader :usage

      def initialize
        @usage = Usage.new(input_tokens: 0, output_tokens: 0, calls: 0)
      end

      def null? = false
      def provider = self.class.name.split("::").last.sub("Client", "").downcase

      # Returns a Hash validated against schema. Retries once with the validation error, then raises InvalidResponse.
      def complete_json(tier:, system:, user:, schema:, max_tokens:)
        messages = [{ role: "user", content: user }]
        sys = "#{system}\n\nAnswer with a single JSON object only. No prose, no code fences."
        last_error = nil
        2.times do
          text, tokens = request(tier: tier, system: sys, messages: messages, max_tokens: max_tokens)
          @usage.add(tokens[:input_tokens], tokens[:output_tokens])
          data, last_error = parse_and_validate(text, schema)
          return data unless last_error

          messages += [{ role: "assistant", content: text },
                       { role: "user", content: "Your reply was invalid: #{last_error}. Reply again with corrected JSON only." }]
        end
        raise InvalidResponse, "LLM reply failed validation twice: #{last_error}"
      end

      def models = {}

      private

      def parse_and_validate(text, schema)
        json = extract_json(text)
        data = JSON.parse(json)
        errors = Schema.validate(data, schema)
        errors.empty? ? [data, nil] : [nil, errors.first(5).join("; ")]
      rescue JSON::ParserError => e
        [nil, "not valid JSON (#{e.message[0, 80]})"]
      end

      def extract_json(text)
        stripped = text.to_s.strip.sub(/\A```(?:json)?\s*/i, "").sub(/\s*```\z/, "")
        first = stripped.index("{")
        last = stripped.rindex("}")
        first && last && last > first ? stripped[first..last] : stripped
      end

      def error_message(response)
        body = JSON.parse(response.body.to_s)
        detail = body.dig("error", "message") || body["message"] || body["error"]
        "HTTP #{response.status}: #{Redactor.text(detail.to_s)[0, 200]}"
      rescue JSON::ParserError
        "HTTP #{response.status}"
      end

      def post_json(conn, path, body, headers = {})
        response = conn.post(path, JSON.generate(body), { "Content-Type" => "application/json" }.merge(headers))
        raise Error.new("LLM request failed (#{error_message(response)})", hint: "Run `slack-tidy doctor` and see docs/llm.md.") unless response.status == 200

        JSON.parse(response.body)
      rescue Faraday::Error => e
        raise Error.new("Cannot reach the LLM endpoint (#{e.class.name.split('::').last})", hint: "Check proxy settings with `slack-tidy doctor`.")
      end

      def text_and_usage(body)
        text = Array(body["content"]).filter_map { |part| part["text"] }.join
        [text, { input_tokens: body.dig("usage", "input_tokens"), output_tokens: body.dig("usage", "output_tokens") }]
      end
    end
  end
end
