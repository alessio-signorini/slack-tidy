# frozen_string_literal: true

require_relative "llm/schema"
require_relative "llm/client"
require_relative "llm/null_client"
require_relative "llm/anthropic_client"
require_relative "llm/bedrock_client"

module SlackTidy
  # Provider selection (§8.1) and its capability status.
  module LLM
    PROVIDERS = %w[bedrock anthropic none].freeze

    module_function

    def provider_name(env, config = nil)
      forced = (config && config["llm.provider"]) || env["SLACK_TIDY_LLM_PROVIDER"]
      forced = forced.to_s.downcase
      unless forced.empty?
        raise ConfigError.new("Unknown LLM provider '#{forced}'.", hint: "Use bedrock, anthropic or none.") unless PROVIDERS.include?(forced)

        return forced
      end
      return "bedrock" unless env["BEDROCK_REGION"].to_s.empty?
      return "anthropic" if !env["ANTHROPIC_API_KEY"].to_s.empty? || env["ANTHROPIC_CREDENTIALS_VIA_PROXY"].to_s.downcase == "true"

      "none"
    end

    def build(env:, config:, logger:)
      case provider_name(env, config)
      when "bedrock" then BedrockClient.new(env: env, config: config, logger: logger)
      when "anthropic" then AnthropicClient.new(env: env, config: config, logger: logger)
      else NullClient.new
      end
    end

    # Hash for Capabilities#set_llm. Static checks only; `doctor` adds a live request.
    def status(env, config)
      name = provider_name(env, config)
      return { status: :missing, reason: "no LLM configured", fix: "Set BEDROCK_REGION or ANTHROPIC_API_KEY (docs/llm.md)" } if name == "none"

      client = build(env: env, config: config, logger: nil)
      problem = misconfiguration(name, client, env)
      detail = { provider: name, models: client.models }
      return { status: :error, reason: problem[0], fix: problem[1], detail: detail } if problem

      { status: :available, detail: detail }
    end

    def misconfiguration(name, client, env)
      if name == "bedrock"
        return ["Bedrock needs a region", "Set BEDROCK_REGION"] if client.region.nil?
        return ["Bedrock model IDs are missing", "Set BEDROCK_MODEL_FAST and BEDROCK_MODEL_SMART"] if client.models.values.any?(&:empty?)

        ["Unknown BEDROCK_AUTH '#{client.auth_mode}'", "Use sigv4 or proxy"] unless %w[sigv4 proxy].include?(client.auth_mode)
      elsif env["ANTHROPIC_API_KEY"].to_s.empty? && !client.via_proxy?
        ["No Anthropic credentials", "Set ANTHROPIC_API_KEY or ANTHROPIC_CREDENTIALS_VIA_PROXY=true"]
      end
    end
  end
end
