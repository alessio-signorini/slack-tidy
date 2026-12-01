# frozen_string_literal: true

module SlackTidy
  module Slack
    # Lists every channel through the first usable strategy (§5.4).
    class Inventory
      Result = Struct.new(:channels, :source, :notes, keyword_init: true)

      def initialize(client, caps)
        @client = client
        @caps = caps
      end

      def fetch(&)
        if @caps.available?(:admin) && @caps.scope?(:admin, "admin.conversations:read")
          result = via_admin(&)
          return result if result
        end
        return via_bot(&) if @caps.available?(:bot)

        raise ConfigError.new("Cannot list channels: no usable token.", hint: "Set SLACK_BOT_TOKEN or SLACK_ADMIN_TOKEN.")
      end

      private

      # TODO(verify): admin.conversations.search parameters and result fields.
      def via_admin(&)
        rows = @client.paginate("admin.conversations.search", role: :admin, key: "conversations", limit: 20, &)
        Result.new(channels: rows.map { |r| channel_from(r, "admin.conversations.search") }.reject(&:is_archived),
                   source: "admin.conversations.search", notes: [])
      rescue ApiError => e
        raise unless e.unavailable?

        nil
      end

      def via_bot(&)
        rows = @client.paginate("conversations.list", role: :bot, key: "channels",
                                                      params: { types: "public_channel,private_channel", exclude_archived: true }, &)
        channels = rows.map { |r| channel_from(r, "conversations.list") }.reject(&:is_archived)
        privates = channels.count(&:private?)
        notes = ["private channels limited to #{privates} where the bot is a member"]
        Result.new(channels: channels, source: "conversations.list", notes: notes)
      end

      def channel_from(row, source)
        Channel.new(id: row["id"], name: row["name"], is_private: row["is_private"] ? true : false,
                    is_archived: row["is_archived"] ? true : false, is_general: row["is_general"] ? true : false,
                    is_shared: row["is_ext_shared"] ? true : false, created: row["created"]&.to_i,
                    member_count: row["num_members"] || row["member_count"], is_member: row["is_member"],
                    topic: text_of(row["topic"]), purpose: text_of(row["purpose"]),
                    team_id: row["context_team_id"] || row["team_id"], source: source)
      end

      def text_of(value)
        value.is_a?(Hash) ? value["value"] : value
      end
    end
  end
end
