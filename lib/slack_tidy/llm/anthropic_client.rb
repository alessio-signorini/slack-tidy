# frozen_string_literal: true

module SlackTidy
  module LLM
    class AnthropicClient < Client
      DEFAULT_BASE = "https://api.anthropic.com"
      DEFAULT_MODELS = { fast: "claude-haiku-5-5", smart: "claude-sonnet-5-5" }.freeze

      def initialize(env:, config:, logger:)
        super()
        @env = env
        @config = config
        @logger = logger
      end

      def via_proxy? = @env["ANTHROPIC_CREDENTIALS_VIA_PROXY"].to_s.downcase == "true"
      def base_url = @env["ANTHROPIC_BASE_URL"].to_s.empty? ? DEFAULT_BASE : @env["ANTHROPIC_BASE_URL"]

      def models
        { fast: model(:fast), smart: model(:smart) }
      end

      def model(tier)
        value = @env["ANTHROPIC_MODEL_#{tier.to_s.upcase}"]
        value.nil? || value.empty? ? DEFAULT_MODELS.fetch(tier) : value
      end

      def request(tier:, system:, messages:, max_tokens:)
        headers = { "anthropic-version" => "2023-06-01" }
        headers["x-api-key"] = @env["ANTHROPIC_API_KEY"].to_s unless via_proxy?
        body = post_json(connection, "/v1/messages", { model: model(tier), max_tokens: max_tokens, system: system, messages: messages }, headers)
        text_and_usage(body)
      end

      private

      def connection
        @connection ||= HTTP.connection(base_url, service: :anthropic, env: @env, logger: @logger, config: @config,
                                                  read_timeout: @config["http.llm_read_timeout"])
      end
    end
  end
end
