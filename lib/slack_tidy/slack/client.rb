# frozen_string_literal: true

require "json"
require "uri"

module SlackTidy
  module Slack
    ROLES = %i[bot admin discovery].freeze
    TOKEN_ENV = { bot: "SLACK_BOT_TOKEN", admin: "SLACK_ADMIN_TOKEN", discovery: "SLACK_DISCOVERY_TOKEN" }.freeze
    BASE_URL = "https://slack.com"

    # Error codes that mean "this strategy is not usable here", so the next strategy should be tried.
    UNAVAILABLE_CODES = %w[
      missing_scope not_allowed_token_type no_permission access_denied not_an_admin not_an_enterprise
      feature_not_enabled permission_denied not_authed invalid_auth account_inactive token_revoked
      not_in_channel channel_not_found method_not_supported_for_channel_type missing_token
      org_login_required restricted_action team_access_not_granted unknown_method
    ].freeze

    class ApiError < Error
      attr_reader :code, :api_method

      def initialize(api_method, code, hint: nil)
        @api_method = api_method
        @code = code.to_s
        super("Slack #{api_method} failed: #{@code}", hint: hint)
      end

      def unavailable?
        UNAVAILABLE_CODES.include?(code)
      end
    end

    Response = Struct.new(:body, :headers)

    module Tokens
      module_function

      def via_proxy?(env)
        env["SLACK_CREDENTIALS_VIA_PROXY"].to_s.downcase == "true"
      end

      def available_roles(env)
        if via_proxy?(env)
          listed = env["SLACK_TOKEN_ROLES"].to_s.split(",").map { |r| r.strip.downcase.to_sym }
          listed = ROLES if listed.empty?
          ROLES & listed
        else
          ROLES.reject { |role| env[TOKEN_ENV[role]].to_s.empty? }
        end
      end
    end

    # Low-level Slack Web API access: tokens per role, proxy-injected credentials, pagination.
    class Client
      attr_reader :roles

      def initialize(env:, config:, logger:, dry_run: false)
        @env = env
        @config = config
        @logger = logger
        @dry_run = dry_run
        @roles = Tokens.available_roles(env)
        @connections = {}
      end

      def role?(role)
        roles.include?(role.to_sym)
      end

      def call(api_method, role:, params: {})
        call_full(api_method, role: role, params: params).body
      end

      def call_full(api_method, role:, params: {}, raw: false)
        raise ApiError.new(api_method, "missing_token") unless role?(role)

        response = perform(connection(role), api_method, params)
        parse(api_method, response, raw: raw)
      rescue Faraday::Error => e
        raise Error.new("Cannot reach Slack (#{e.class.name.split('::').last})",
                        hint: "Check network and proxy settings with `slack-tidy doctor`.")
      end

      # Follows response_metadata.next_cursor (or the top-level next_cursor used by admin methods).
      def paginate(api_method, role:, key:, params: {}, limit: 200, &)
        paginate_with_more(api_method, role: role, key: key, params: params, limit: limit, &).first
      end

      # Like paginate, but can stop after max_pages. Returns [items, more] where more is true if pages remain.
      def paginate_with_more(api_method, role:, key:, params: {}, limit: 200, max_pages: nil)
        items = []
        cursor = nil
        pages = 0
        loop do
          body = call(api_method, role: role, params: params.merge(limit: limit, cursor: cursor).compact)
          page = Array(body[key])
          items.concat(page)
          yield page if block_given?
          pages += 1
          cursor = (body["next_cursor"] || body.dig("response_metadata", "next_cursor")).to_s
          return [items, !cursor.empty?] if cursor.empty? || (max_pages && pages >= max_pages)
        end
      end

      private

      def connection(role)
        @connections[role] ||= begin
          headers = {}
          headers["Authorization"] = "Bearer #{@env[TOKEN_ENV[role]]}" unless Tokens.via_proxy?(@env)
          HTTP.connection(BASE_URL, service: :slack, role: role, headers: headers, env: @env,
                                    logger: @logger, dry_run: @dry_run, config: @config)
        end
      end

      def perform(conn, api_method, params)
        path = "/api/#{api_method}"
        return conn.get(path, flatten(params)) unless use_post?(api_method)

        if api_method.start_with?("chat.")
          conn.post(path, JSON.generate(params), "Content-Type" => "application/json; charset=utf-8")
        else
          conn.post(path, URI.encode_www_form(flatten(params)), "Content-Type" => "application/x-www-form-urlencoded")
        end
      end

      # admin.* and discovery.* methods are called with POST; they never have side effects when read-only.
      def use_post?(api_method)
        HTTP.write_method?(api_method) || api_method.start_with?("admin.", "discovery.")
      end

      def flatten(params)
        params.transform_values { |v| v.is_a?(Array) ? v.join(",") : v }
      end

      def parse(api_method, response, raw:)
        content_type = response.headers["content-type"].to_s
        if raw && !content_type.include?("json") && response.status == 200
          return Response.new(response.body,
                              response.headers)
        end

        raise ApiError.new(api_method, "ratelimited") if response.status == 429

        body = JSON.parse(response.body.to_s)
        raise ApiError.new(api_method, body["error"] || "unknown_error") unless body["ok"]

        Response.new(body, response.headers)
      rescue JSON::ParserError
        raise Error.new("Slack #{api_method} returned a non-JSON response (HTTP #{response.status})",
                        hint: "A proxy may be intercepting the request. Run `slack-tidy doctor`.")
      end
    end
  end
end
