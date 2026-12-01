# frozen_string_literal: true

module SlackTidy
  module Archive
    # §6.5 step 2. Verifies whether a human asked to keep a warned channel.
    class KeepSignal
      Result = Struct.new(:status, :reasons, keyword_init: true) do
        def keep? = status == :keep
        def none? = status == :none
        def unknown? = status == :unknown
      end

      def initialize(client, caps)
        @client = client
        @caps = caps
        @identity = Slack::Identity.new(user_id: caps.bot_user_id, bot_id: caps.bot_id)
        @discovery = Slack::Discovery.new(client)
      end

      def check(channel, warning)
        reasons = []
        bot_result = via_bot(channel, warning, reasons)
        return Result.new(status: :keep, reasons: reasons) if reasons.any?
        return Result.new(status: :none, reasons: []) if bot_result == :verified

        via_discovery(channel, warning, reasons)
      end

      private

      # :verified when all three checks could run, :partial otherwise.
      def via_bot(channel, warning, reasons)
        return :partial unless @caps.available?(:bot) && @caps.scope?(:bot, "reactions:read")

        steps = [-> { reaction_users(channel, warning) }, -> { reply_users(channel, warning) }, -> { later_messages(channel, warning) }]
        steps.map { |step| run_step(step, reasons) }.all? ? :verified : :partial
      end

      def run_step(step, reasons)
        found = step.call
        reasons.concat(found)
        true
      rescue Slack::ApiError => e
        raise unless e.unavailable?

        false
      end

      def reaction_users(channel, warning)
        body = @client.call("reactions.get", role: :bot, params: { channel: channel.id, timestamp: warning.message_ts, full: true })
        users = Array(body.dig("message", "reactions")).flat_map { |r| Array(r["users"]) }.uniq - [@identity.user_id]
        users.map { |u| "reaction from #{u}" }
      end

      def reply_users(channel, warning)
        body = @client.paginate("conversations.replies", role: :bot, key: "messages",
                                                         params: { channel: channel.id, ts: warning.message_ts })
        humans = body.reject { |m| m["ts"] == warning.message_ts }.select { |m| Slack::Classifier.kind(m, @identity) == :human }
        humans.map { |m| "thread reply from #{m['user']}" }
      end

      def later_messages(channel, warning)
        messages = @client.paginate("conversations.history", role: :bot, key: "messages",
                                                             params: { channel: channel.id, oldest: warning.message_ts })
        messages.select { |m| Slack::Classifier.kind(m, @identity) == :human }.map { |m| "message from #{m['user']} after the warning" }
      end

      def via_discovery(channel, warning, reasons)
        return Result.new(status: :unknown, reasons: ["cannot verify keep signal (needs reactions:read or Discovery)"]) unless @caps.available?(:discovery)

        messages = @discovery.history(channel.id, oldest: warning.message_ts)
        parent = messages.find { |m| m["ts"] == warning.message_ts }
        reactors = Array(parent && parent["reactions"]).flat_map { |r| Array(r["users"]) }.uniq - [@identity.user_id]
        reasons.concat(reactors.map { |u| "reaction from #{u}" })
        humans = messages.select { |m| Slack::Classifier.kind(m, @identity) == :human }
        reasons.concat(humans.map { |m| "message from #{m['user']} after the warning" })
        Result.new(status: reasons.any? ? :keep : :none, reasons: reasons)
      rescue Slack::ApiError => e
        raise unless e.unavailable?

        Result.new(status: :unknown, reasons: ["cannot verify keep signal (#{e.code})"])
      end
    end
  end
end
