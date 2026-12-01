# frozen_string_literal: true

module SlackTidy
  module Archive
    # Stale rules (§6.1) and what the current capabilities allow us to do with a channel.
    module Rules
      module_function

      # :unknown, :inactive, :bot_only or nil (active)
      def stale_kind(activity, config, now)
        return :unknown if activity.nil? || activity.unknown?

        age = Ts.age_days(activity.last_message_ts, now)
        return :inactive if age.nil? || age >= config["archive.inactive_days"]
        return nil if activity.human_unknown

        human_age = Ts.age_days(activity.last_human_ts, now)
        return :bot_only if (human_age.nil? || human_age >= config["archive.human_inactive_days"]) && activity.last_bot_ts

        nil
      end

      def too_young?(channel, config, now)
        age = Ts.age_days(channel.created, now)
        !age.nil? && age < config["archive.min_channel_age_days"]
      end

      # Returns nil if we can warn, otherwise the reason we cannot.
      def cannot_warn_reason(channel, caps, config)
        return "no bot token (set SLACK_BOT_TOKEN with chat:write)" unless caps.available?(:bot) && caps.scope?(:bot, "chat:write")

        if channel.private?
          return nil if channel.is_member
          return nil if config["archive.invite_bot_to_private"] && caps.available?(:admin)

          "private channel and the bot is not a member (set archive.invite_bot_to_private: true with an admin token)"
        elsif channel.is_member == false && !caps.scope?(:bot, "chat:write.public")
          "bot is not a member and chat:write.public is missing"
        end
      end

      def cannot_archive_reason(channel, caps)
        return nil if caps.available?(:admin) && caps.scope?(:admin, "admin.conversations:write")
        return nil if caps.available?(:bot) && channel.is_member && caps.scope?(:bot, channel.private? ? "groups:write" : "channels:manage")

        "no admin token, and the bot is not a member with archive scopes"
      end

      def keep_verifiable?(caps)
        (caps.available?(:bot) && caps.scope?(:bot, "reactions:read")) || caps.available?(:discovery)
      end
    end
  end
end
