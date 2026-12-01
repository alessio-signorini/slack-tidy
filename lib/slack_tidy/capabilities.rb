# frozen_string_literal: true

require "time"

module SlackTidy
  # What this run can do, probed once. Every feature degrades from this object instead of crashing.
  class Capabilities
    Entry = Struct.new(:name, :status, :reason, :fix, :detail, keyword_init: true) do
      def available? = status == :available
    end
    Feature = Struct.new(:name, :status, :source, :note, :fix, keyword_init: true)

    INFORMATIONAL = %i[enterprise].freeze
    ARCHIVE_CAPS = %i[bot admin analytics discovery].freeze
    CLEANUP_CAPS = %i[admin].freeze
    MERGE_CAPS = %i[bot admin discovery llm].freeze
    ALL_CAPS = %i[bot admin analytics discovery llm].freeze

    BOT_SCOPES = %w[channels:read groups:read channels:history groups:history chat:write chat:write.public
                    reactions:read channels:manage groups:write].freeze
    ADMIN_SCOPES = %w[admin.conversations:read admin.conversations:write admin.analytics:read].freeze

    attr_reader :entries, :identities

    def self.probe(client, llm: nil, now: Time.now)
      caps = new
      %i[bot admin].each { |role| caps.probe_role(client, role) }
      caps.probe_analytics(client, now)
      caps.probe_discovery(client)
      caps.probe_enterprise
      caps.set_llm(llm)
      caps
    end

    def initialize
      @entries = {}
      @identities = {}
    end

    def [](name) = entries[name.to_sym]
    def available?(name) = entries[name.to_sym]&.available? || false
    def status(name) = entries[name.to_sym]&.status || :missing

    def add(name, status, reason: nil, fix: nil, detail: nil)
      entries[name] = Entry.new(name: name, status: status, reason: reason, fix: fix, detail: detail)
    end

    def probe_role(client, role)
      env_name = Slack::TOKEN_ENV[role]
      unless client.role?(role)
        return add(role, :missing, reason: "no #{role} token",
                                   fix: "Set #{env_name} (docs/slack-app-setup.md)")
      end

      response = client.call_full("auth.test", role: role)
      scopes = response.headers["x-oauth-scopes"]&.split(",")&.map(&:strip)
      identities[role] = response.body.slice("team_id", "team", "enterprise_id", "user_id", "bot_id", "user", "url")
                                 .merge("scopes" => scopes)
      add(role, :available, detail: identities[role])
    rescue Slack::ApiError => e
      add(role, :error, reason: "auth.test failed: #{e.code}", fix: "Check #{env_name} is a valid #{role} token.")
    rescue Error => e
      add(role, :error, reason: e.message, fix: e.hint)
    end

    def probe_analytics(client, now)
      unless available?(:admin)
        return add(:analytics, :missing, reason: "needs the admin token",
                                         fix: "Set SLACK_ADMIN_TOKEN with admin.analytics:read")
      end

      client.call("admin.analytics.getFile", role: :admin,
                                             params: { type: "public_channel", metadata_only: true,
                                                       date: (now.utc - 86_400).strftime("%Y-%m-%d") })
      add(:analytics, :available)
    rescue Slack::ApiError => e
      add(:analytics, e.unavailable? ? :missing : :error, reason: "admin.analytics.getFile: #{e.code}",
                                                          fix: "Enterprise Grid plus the admin.analytics:read user scope are required.")
    rescue Error => e
      add(:analytics, :error, reason: e.message, fix: e.hint)
    end

    def probe_discovery(client)
      unless client.role?(:discovery)
        return add(:discovery, :missing, reason: "no discovery token",
                                         fix: "Set SLACK_DISCOVERY_TOKEN (Enterprise only; ask Slack to enable the Discovery API)")
      end

      client.call(Slack::Discovery::METHODS.fetch(:list_conversations), role: :discovery, params: { limit: 1 })
      add(:discovery, :available)
    rescue Slack::ApiError => e
      add(:discovery, e.unavailable? ? :missing : :error, reason: "Discovery API: #{e.code}",
                                                          fix: "Check the Discovery API is enabled for your org.")
    rescue Error => e
      add(:discovery, :error, reason: e.message, fix: e.hint)
    end

    def probe_enterprise
      enterprise_id = identities.values.map { |i| i["enterprise_id"] }.compact.first
      if enterprise_id
        add(:enterprise, :available, detail: { "enterprise_id" => enterprise_id })
      else
        add(:enterprise, :missing, reason: "not an Enterprise org (or no token to tell)")
      end
    end

    # info: {status:, reason:, fix:, detail:} from the LLM provider selection.
    def set_llm(info)
      info ||= { status: :missing, reason: "no LLM configured",
                 fix: "Set BEDROCK_REGION or ANTHROPIC_API_KEY (docs/llm.md)" }
      add(:llm, info[:status], reason: info[:reason], fix: info[:fix], detail: info[:detail])
    end

    def enterprise? = available?(:enterprise)
    def team_name = identities.values.map { |i| i["team"] }.compact.first
    def team_id = identities.values.map { |i| i["team_id"] }.compact.first
    def bot_user_id = identities.dig(:bot, "user_id")
    def bot_id = identities.dig(:bot, "bot_id")

    def scopes(role) = identities.dig(role, "scopes")

    # Unknown scopes (no header seen) are assumed present.
    def scope?(role, scope)
      list = scopes(role)
      list.nil? || list.include?(scope)
    end

    def missing_scopes(role)
      list = scopes(role)
      return [] if list.nil?

      (role == :bot ? BOT_SCOPES : ADMIN_SCOPES) - list
    end

    def degraded?(names = ALL_CAPS)
      names.any? { |n| status(n) != :available }
    end

    def problems(names = ALL_CAPS)
      names.reject { |n| status(n) == :available }.map { |n| entries[n] }.compact
    end

    # Ordered per the §5.4 strategies. The first available strategy wins.
    def features
      [list_feature, public_activity_feature, private_activity_feature, warn_feature,
       keep_signal_feature, archive_feature, delete_feature]
    end

    private

    def feature(name, status, source, note = nil, fix = nil)
      Feature.new(name: name, status: status, source: source, note: note, fix: fix)
    end

    def admin_scope?(scope) = available?(:admin) && scope?(:admin, scope)
    def bot_scope?(scope) = available?(:bot) && scope?(:bot, scope)

    def list_feature
      if admin_scope?("admin.conversations:read")
        feature("List all channels", :ok, "admin.conversations.search")
      elsif bot_scope?("channels:read")
        feature("List all channels", :partial, "conversations.list",
                "private channels limited to those where the bot is a member",
                "Add an admin token with admin.conversations:read")
      else
        feature("List all channels", :missing, nil, "cannot inventory channels",
                "Set SLACK_BOT_TOKEN or SLACK_ADMIN_TOKEN")
      end
    end

    def public_activity_feature
      return feature("Activity (public)", :ok, "admin.analytics.getFile") if available?(:analytics)
      return feature("Activity (public)", :ok, "discovery history") if available?(:discovery)
      if bot_scope?("channels:history")
        return feature("Activity (public)", :partial, "conversations.history", "bot must be a member of each channel",
                       "Enable analytics or Discovery")
      end

      feature("Activity (public)", :missing, nil, "activity is unknown, so no channel is auto-warned",
              "Add channels:history")
    end

    def private_activity_feature
      return feature("Activity (private)", :ok, "discovery history") if available?(:discovery)
      if bot_scope?("groups:history")
        return feature("Activity (private)", :partial, "conversations.history", "only private channels the bot is in",
                       "Enable Discovery")
      end

      feature("Activity (private)", :missing, nil, "private channel activity unknown",
              "Add groups:history or Discovery")
    end

    def warn_feature
      if bot_scope?("chat:write")
        feature("Post warnings", :ok, "chat.postMessage",
                bot_scope?("chat:write.public") ? nil : "public channels need chat:write.public or bot membership")
      else
        feature("Post warnings", :missing, nil, "cannot warn channels", "Set SLACK_BOT_TOKEN with chat:write")
      end
    end

    def keep_signal_feature
      if bot_scope?("reactions:read")
        feature("Verify keep signals", :ok, "conversations.replies + reactions.get")
      elsif available?(:discovery)
        feature("Verify keep signals", :ok, "discovery history")
      else
        feature("Verify keep signals", :missing, nil, "archive apply will refuse to archive",
                "Add reactions:read or Discovery")
      end
    end

    def archive_feature
      if admin_scope?("admin.conversations:write")
        feature("Archive", :ok, "admin.conversations.archive")
      elsif bot_scope?("channels:manage")
        feature("Archive", :partial, "conversations.archive", "bot must be a member of the channel",
                "Add the admin token")
      else
        feature("Archive", :missing, nil, "cannot archive", "Set SLACK_ADMIN_TOKEN with admin.conversations:write")
      end
    end

    def delete_feature
      if admin_scope?("admin.conversations:write")
        feature("Delete", :ok, "admin.conversations.delete")
      else
        feature("Delete", :missing, nil, "cleanup apply refuses",
                "Set SLACK_ADMIN_TOKEN with admin.conversations:write")
      end
    end
  end
end
