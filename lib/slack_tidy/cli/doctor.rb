# frozen_string_literal: true

module SlackTidy
  module CLI
    # Connectivity, proxy, token, scope and LLM checks, ending with the capability matrix.
    class Doctor
      SERVICES = {
        slack: "https://slack.com",
        anthropic: "https://api.anthropic.com",
        bedrock: "https://bedrock-runtime.amazonaws.com"
      }.freeze

      def initialize(context)
        @ctx = context
      end

      # Returns the exit code: 0 full capabilities, 2 degraded, 3 no credentials.
      def call
        if @ctx.client.roles.empty?
          raise ConfigError.new("No Slack credentials found.",
                                hint: "Set SLACK_BOT_TOKEN, SLACK_ADMIN_TOKEN or SLACK_DISCOVERY_TOKEN, " \
                                      "or SLACK_CREDENTIALS_VIA_PROXY=true.")
        end

        caps = @ctx.capabilities
        ping_llm(caps)
        degraded = caps.degraded?
        @ctx.json? ? emit_json(caps, degraded) : print_report(caps)
        degraded ? EXIT_DEGRADED : EXIT_OK
      end

      private

      # One tiny request through the shared HTTP layer, to prove the LLM endpoint and proxy work.
      def ping_llm(caps)
        client = @ctx.llm
        return if client.null? || !caps.available?(:llm)

        client.complete_json(tier: :fast, system: "Reply with {\"ok\": true}.", user: "ping", max_tokens: 20,
                             schema: { type: :object, required: [:ok], properties: { ok: { type: :boolean } } })
      rescue Error => e
        caps.add(:llm, :error, reason: e.message, fix: e.hint, detail: caps[:llm]&.detail)
      end

      def llm_line(caps)
        detail = caps[:llm]&.detail
        return nil unless detail

        models = detail[:models].map { |tier, id| "#{tier}=#{id}" }.join(", ")
        "LLM: #{detail[:provider]} (#{models})"
      end

      def proxies
        SERVICES.to_h do |service, url|
          base = service_url(service, url)
          [service, HTTP::Proxy.display(base, service: service, env: @ctx.env)]
        end
      end

      def service_url(service, default)
        return default unless service == :anthropic

        @ctx.env["ANTHROPIC_BASE_URL"].to_s.empty? ? default : @ctx.env["ANTHROPIC_BASE_URL"]
      end

      def debug_bodies?
        @ctx.env["SLACK_TIDY_DEBUG_BODIES"].to_s.downcase == "true"
      end

      def emit_json(caps, degraded)
        @ctx.emit_json(CapabilityReport.to_h(caps).merge(
                         config: { path: @ctx.config.path, effective: @ctx.config.effective },
                         proxies: proxies, llm: caps[:llm]&.detail, degraded: degraded, debug_bodies: debug_bodies?
                       ))
      end

      def print_report(caps)
        out = @ctx.out
        pastel = @ctx.pastel
        out.puts pastel.bold("slack-tidy doctor")
        out.puts "Config: #{@ctx.config.path || '(defaults, no config file)'}"
        out.puts pastel.yellow("⚠ SLACK_TIDY_DEBUG_BODIES=true: request and response bodies are logged.") if debug_bodies?
        out.puts "Proxy: #{proxies.map { |name, value| "#{name}=#{value}" }.join(', ')}"
        out.puts llm_line(caps) if llm_line(caps)
        out.puts
        out.puts pastel.bold("Effective configuration")
        @ctx.config.effective.each { |key, value| out.puts "  #{key}: #{value.inspect}" }
        out.puts
        CapabilityReport.header(caps, Capabilities::ALL_CAPS + Capabilities::INFORMATIONAL, pastel).each { |l| out.puts l }
        out.puts
        out.puts CapabilityReport.matrix(caps, pastel)
        scope_warnings(caps).each { |line| out.puts pastel.yellow(line) }
        out.puts
        out.puts(caps.degraded? ? pastel.yellow("Degraded: some features are limited (exit 2).") : pastel.green("All capabilities available."))
      end

      def scope_warnings(caps)
        %i[bot admin].filter_map do |role|
          missing = caps.missing_scopes(role)
          "⚠ #{role} token lacks scopes: #{missing.join(', ')}" unless missing.empty?
        end
      end
    end
  end
end
