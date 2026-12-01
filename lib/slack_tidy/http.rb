# frozen_string_literal: true

require "faraday"
require "faraday/retry"
require "ipaddr"
require "uri"
require_relative "version"

module SlackTidy
  # The single HTTP layer used for Slack, Anthropic and Bedrock.
  module HTTP
    SERVICE_PROXY_VARS = {
      slack: "SLACK_PROXY",
      anthropic: "ANTHROPIC_PROXY",
      bedrock: "BEDROCK_PROXY"
    }.freeze

    # Slack methods that never modify anything. Anything not listed here is treated as a write.
    # TODO(verify): Discovery method names are confirmed in Phase 3 against the org's Discovery docs.
    SLACK_READ_METHODS = %w[
      auth.test
      conversations.list conversations.history conversations.replies conversations.members conversations.info
      reactions.get
      users.info users.list team.info
      admin.conversations.search admin.analytics.getFile admin.conversations.getConversationPrefs
    ].freeze

    # Rejects Slack write methods when dry-run is active, before any request leaves the process.
    class DryRunGuard < Faraday::Middleware
      def initialize(app, dry_run: false)
        super(app)
        @dry_run = dry_run
      end

      def call(env)
        if @dry_run && HTTP.slack_write?(env.url)
          raise DryRunViolation.new("Blocked Slack write #{HTTP.slack_method(env.url)} in dry-run mode.",
                                    hint: "Re-run without --dry-run to apply changes.")
        end

        @app.call(env)
      end
    end

    # Logs method, host, path, status and latency. Never logs headers, query values or bodies
    # (bodies only with SLACK_TIDY_DEBUG_BODIES=true).
    class RequestLogger < Faraday::Middleware
      def initialize(app, logger:, debug_bodies: false)
        super(app)
        @logger = logger
        @debug_bodies = debug_bodies
      end

      def call(env)
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        @app.call(env).on_complete do |response|
          log(env, response.status, started)
          log_bodies(env, response)
        end
      rescue Faraday::Error => e
        @logger&.debug("#{env.method.to_s.upcase} #{env.url.host}#{env.url.path} failed: #{e.class}")
        raise
      end

      private

      def log(env, status, started)
        elapsed = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
        @logger&.debug("#{env.method.to_s.upcase} #{env.url.host}#{env.url.path} -> #{status} (#{elapsed}ms)")
      end

      def log_bodies(env, response)
        return unless @debug_bodies

        @logger&.debug("request body: #{env.request_body}")
        @logger&.debug("response body: #{response.body}")
      end
    end

    module_function

    # POST is retried only when it cannot have been processed twice: Slack writes are retried on 429 or a failed
    # connection, never after a 5xx or a timeout. Reads and LLM calls are safe to retry.
    def retry_post?(env, exception)
      return true unless env.url.host.to_s.end_with?("slack.com")
      return true unless write_method?(slack_method(env.url))

      env.status == 429 || exception.is_a?(Faraday::ConnectionFailed)
    end

    def slack_method(url)
      url.path.to_s.split("/").last.to_s
    end

    def slack_write?(url)
      return false unless url.host.to_s.end_with?("slack.com")

      write_method?(slack_method(url))
    end

    # Unknown methods count as writes. The Discovery API is read-only.
    def write_method?(name)
      return false if name.start_with?("discovery.")

      !SLACK_READ_METHODS.include?(name)
    end

    # Builds a Faraday connection for one service.
    #   service: :slack, :anthropic, :bedrock or :generic
    #   role:    Slack token role (bot/admin/discovery). Sent as X-Slack-Tidy-Token-Role when
    #            credentials are injected by a proxy.
    # rubocop:disable Metrics/ParameterLists
    def connection(base_url, service: :generic, role: nil, headers: {}, env: ENV, logger: nil,
                   dry_run: false, config: nil, read_timeout: nil)
      http = config ? config["http"] : {}
      timeouts = {
        connect: http["connect_timeout"] || 10,
        read: read_timeout || http["read_timeout"] || 60
      }
      attempts = http["max_attempts"] || 5
      debug_bodies = env["SLACK_TIDY_DEBUG_BODIES"].to_s.downcase == "true"

      Faraday.new(url: base_url, headers: default_headers(role, headers, env)) do |f|
        f.use DryRunGuard, dry_run: dry_run
        f.request :retry, retry_options(attempts, logger)
        f.use RequestLogger, logger: logger, debug_bodies: debug_bodies
        f.options.timeout = timeouts[:read]
        f.options.open_timeout = timeouts[:connect]
        proxy = Proxy.for(base_url, service: service, env: env)
        f.proxy = proxy if proxy
        ca = Proxy.ca_bundle(env)
        f.ssl.ca_file = ca if ca
        f.adapter :net_http
      end
    end

    # rubocop:enable Metrics/ParameterLists

    def default_headers(role, extra, env)
      headers = { "User-Agent" => "slack-tidy/#{VERSION}" }
      headers["X-Slack-Tidy-Token-Role"] = role.to_s if role && env["SLACK_CREDENTIALS_VIA_PROXY"].to_s.downcase == "true"
      headers.merge(extra)
    end

    def retry_options(attempts, logger)
      {
        max: attempts - 1,
        interval: 0.5,
        backoff_factor: 2,
        interval_randomness: 0.5,
        retry_statuses: [429, 500, 502, 503, 504],
        methods: %i[get put delete head options],
        retry_if: ->(env, exception) { HTTP.retry_post?(env, exception) },
        exceptions: [Faraday::RetriableResponse, Faraday::ConnectionFailed, Faraday::TimeoutError, Faraday::SSLError,
                     Errno::ECONNRESET, Errno::ETIMEDOUT],
        retry_block: lambda { |env:, exception:, retry_count:, will_retry_in:, **|
          reason = exception ? exception.class.name : "HTTP #{env.status}"
          logger&.warn("retrying #{env.url.host} after #{reason} in #{will_retry_in.round(1)}s " \
                       "(retry #{retry_count + 1})")
        }
      }
    end

    # Proxy and CA selection, kept free of Faraday so it is easy to test.
    module Proxy
      module_function

      # Returns the proxy URL for a request to base_url, or nil.
      def for(base_url, service: :generic, env: ENV)
        override = service_override(service, env)
        return nil if override&.casecmp?("none")

        uri = URI.parse(base_url)
        return override if override

        return nil if bypass?(uri.host, uri.port, env_value(env, "NO_PROXY"))

        https = uri.scheme == "https"
        env_value(env, https ? "HTTPS_PROXY" : "HTTP_PROXY")
      end

      def service_override(service, env)
        name = SERVICE_PROXY_VARS[service]
        value = name && env[name]
        value.nil? || value.empty? ? nil : value
      end

      def env_value(env, name)
        [name, name.downcase].each do |key|
          value = env[key]
          return value unless value.nil? || value.empty?
        end
        nil
      end

      def bypass?(host, port, no_proxy)
        return false if no_proxy.nil?

        no_proxy.split(",").map(&:strip).reject(&:empty?).any? { |entry| entry_matches?(entry, host, port) }
      end

      def entry_matches?(entry, host, port)
        return true if entry == "*"

        pattern, entry_port = entry.split(":", 2) unless entry.include?("/")
        pattern ||= entry
        return false if entry_port && entry_port.to_i != port

        cidr_match?(pattern, host) || host_match?(pattern, host)
      end

      def host_match?(pattern, host)
        pattern = pattern.delete_prefix("*").delete_prefix(".").downcase
        host = host.to_s.downcase
        host == pattern || host.end_with?(".#{pattern}")
      end

      def cidr_match?(pattern, host)
        return false unless pattern.include?("/")

        IPAddr.new(pattern).include?(IPAddr.new(host))
      rescue IPAddr::Error
        false
      end

      def ca_bundle(env)
        %w[SLACK_TIDY_CA_BUNDLE SSL_CERT_FILE].each do |name|
          value = env[name]
          return value if value && !value.empty? && File.exist?(value)
        end
        nil
      end

      # Proxy URL with the password masked, for display in `doctor`.
      def display(base_url, service:, env: ENV)
        Redactor.proxy(self.for(base_url, service: service, env: env)) || "none"
      end
    end
  end
end
