# frozen_string_literal: true

module SlackTidy
  module Archive
    # `archive warn`: posts the warning, with metadata, and records it. State of record is the Slack message.
    class Warner
      Result = Struct.new(:entry, :outcome, :note, :action, keyword_init: true)

      def initialize(context, gate)
        @ctx = context
        @gate = gate
        @message = WarningMessage.new(context.config)
      end

      def run(entries)
        entries.map { |entry| warn_one(entry) }
      end

      private

      def warn_one(entry)
        channel = entry.channel
        if needs_invite?(channel)
          invite = @gate.write(action: "invite_bot", channel: channel, count: false) { invite_bot(channel) }
          return Result.new(entry: entry, action: :warn, outcome: invite, note: "could not add the bot: #{invite.reason}") if invite.failed? || invite.skipped?
        end
        warned_at = @ctx.now
        archive_after = warned_at + (@ctx.config["archive.grace_days"] * 86_400)
        outcome = @gate.write(action: "warn", channel: channel, detail: entry.rule) do
          post(entry, warned_at, archive_after)
        end
        Result.new(entry: entry, action: :warn, outcome: outcome, note: "archive on #{archive_after.strftime('%Y-%m-%d')}")
      end

      def needs_invite?(channel)
        channel.private? && !channel.is_member && @ctx.config["archive.invite_bot_to_private"] && @ctx.capabilities.available?(:admin)
      end

      # TODO(verify): admin.conversations.invite parameters (channel_id, user_ids; some orgs also need team_id).
      def invite_bot(channel)
        @ctx.client.call("admin.conversations.invite", role: :admin,
                                                       params: { channel_id: channel.id, user_ids: [@ctx.capabilities.bot_user_id] })
      end

      def post(entry, warned_at, archive_after)
        params = @message.params(channel: entry.channel, activity: entry.activity, warned_at: warned_at,
                                 archive_after: archive_after, rule: entry.rule, run_id: @ctx.run_id)
        body = @ctx.client.call("chat.postMessage", role: :bot, params: params)
        @ctx.store.save_warning(Warning.new(channel_id: entry.channel.id, message_ts: body["ts"], warned_at: warned_at,
                                            archive_after: archive_after, rule: entry.rule, run_id: @ctx.run_id,
                                            source: "posted by this run"))
        body
      end
    end
  end
end
