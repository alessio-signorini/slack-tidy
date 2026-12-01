# frozen_string_literal: true

module SlackTidy
  module Archive
    # `archive apply`: acknowledges keep signals and archives channels that were warned, outlived the grace
    # period and have a verified absence of keep signals.
    class Applier
      Result = Struct.new(:entry, :action, :outcome, :note, keyword_init: true)

      def initialize(context, gate)
        @ctx = context
        @gate = gate
        @caps = context.capabilities
      end

      def acknowledge(entry)
        warning = entry.warning
        kept_at = @ctx.now
        next_check = kept_at + (@ctx.config["archive.keep_cooldown_days"] * 86_400)
        outcome = @gate.write(action: "keep_ack", channel: entry.channel, count: false, detail: entry.reason) do
          body = @ctx.client.call("chat.postMessage", role: :bot, params: ack_params(entry, kept_at, next_check))
          @ctx.store.mark_kept(entry.channel.id, warning.message_ts, kept_at)
          body
        end
        Result.new(entry: entry, action: :keep_ack, outcome: outcome, note: "next check after #{next_check.strftime('%Y-%m-%d')}")
      end

      def archive(entry)
        guard!(entry)
        outcome = @gate.write(action: "archive", channel: entry.channel, detail: entry.reason) do
          archive_channel(entry.channel)
          @ctx.store.remove_channel(entry.channel.id)
        end
        Result.new(entry: entry, action: :archive, outcome: outcome, note: entry.reason)
      end

      private

      # Defense in depth for §10.4 rule 4: the planner already did this check.
      def guard!(entry)
        warning = entry.warning
        return if entry.bucket == :ready && warning && @ctx.now >= warning.archive_after && !warning.kept?

        raise Error, "Refusing to archive ##{entry.channel.name}: it was not warned by slack-tidy or the grace period is not over."
      end

      def ack_params(entry, kept_at, next_check)
        { channel: entry.channel.id, thread_ts: entry.warning.message_ts,
          text: "Thanks, keeping this channel. Next check after #{next_check.strftime('%Y-%m-%d')}.",
          metadata: { event_type: Slack::Messages::EVENT_KEPT,
                      event_payload: { version: 1, warning_ts: entry.warning.message_ts, kept_at: kept_at.iso8601 } } }
      end

      def archive_channel(channel)
        if @caps.available?(:admin) && @caps.scope?(:admin, "admin.conversations:write")
          begin
            return @ctx.client.call("admin.conversations.archive", role: :admin, params: { channel_id: channel.id })
          rescue Slack::ApiError => e
            raise unless e.unavailable? && @caps.available?(:bot)
          end
        end
        @ctx.client.call("conversations.archive", role: :bot, params: { channel: channel.id })
      end
    end
  end
end
