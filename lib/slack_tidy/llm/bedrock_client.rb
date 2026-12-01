# frozen_string_literal: true

require "aws-sigv4"
require "aws-sdk-core"
require "cgi"

module SlackTidy
  module LLM
    # Bedrock InvokeModel with the Anthropic Messages body. Uses the shared HTTP layer and aws-sigv4 only.
    class BedrockClient < Client
      def initialize(env:, config:, logger:, credentials: nil)
        super()
        @env = env
        @config = config
        @logger = logger
        @credentials = credentials
      end

      def region = [@env["BEDROCK_REGION"], @env["AWS_REGION"]].find { |v| v && !v.empty? }
      def auth_mode = (@env["BEDROCK_AUTH"].to_s.empty? ? "sigv4" : @env["BEDROCK_AUTH"].downcase)

      def base_url
        endpoint = @env["BEDROCK_ENDPOINT"].to_s
        endpoint.empty? ? "https://bedrock-runtime.#{region}.amazonaws.com" : endpoint
      end

      def models
        { fast: @env["BEDROCK_MODEL_FAST"].to_s, smart: @env["BEDROCK_MODEL_SMART"].to_s }
      end

      def request(tier:, system:, messages:, max_tokens:)
        model_id = models.fetch(tier)
        raise Error.new("BEDROCK_MODEL_#{tier.to_s.upcase} is not set.", hint: "Set a model ID or inference profile ARN (docs/llm.md).") if model_id.empty?

        path = "/model/#{CGI.escape(model_id)}/invoke"
        payload = JSON.generate(anthropic_version: "bedrock-2023-05-31", max_tokens: max_tokens, system: system, messages: messages)
        headers = { "Content-Type" => "application/json", "Accept" => "application/json" }
        headers.merge!(signature_headers(path, payload, headers)) if auth_mode == "sigv4"
        response = connection.post(path, payload, headers)
        unless response.status == 200
          raise Error.new("Bedrock request failed (#{error_message(response)})",
                          hint: "Check model access and IAM bedrock:InvokeModel (docs/llm.md).")
        end

        text_and_usage(JSON.parse(response.body))
      rescue Faraday::Error => e
        raise Error.new("Cannot reach Bedrock (#{e.class.name.split('::').last})", hint: "Check proxy settings with `slack-tidy doctor`.")
      end

      private

      def connection
        @connection ||= HTTP.connection(base_url, service: :bedrock, env: @env, logger: @logger, config: @config,
                                                  read_timeout: @config["http.llm_read_timeout"])
      end

      def signature_headers(path, payload, headers)
        creds = @credentials || Aws::CredentialProviderChain.new.resolve
        raise Error.new("No AWS credentials found.", hint: "Set AWS_ACCESS_KEY_ID/AWS_SECRET_ACCESS_KEY, AWS_PROFILE, or use BEDROCK_AUTH=proxy.") unless creds

        signer = Aws::Sigv4::Signer.new(service: "bedrock", region: region, credentials_provider: creds)
        signer.sign_request(http_method: "POST", url: "#{base_url}#{path}", headers: headers, body: payload).headers
      end
    end
  end
end
