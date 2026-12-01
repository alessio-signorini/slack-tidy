# frozen_string_literal: true

require "json"

module SlackTidy
  module Archive
    # `archive scan`: inventory plus activity into the cache, channel by channel so an interrupted
    # scan resumes where it stopped. Also discovers existing warnings (state lives in Slack).
    class Scanner
      SCAN = "archive"

      Result = Struct.new(:channels, :notes, :source, :unknown, :resumed, keyword_init: true)

      def initialize(context, exclusions: nil)
        @ctx = context
        @exclusions = exclusions || Exclusions.new(context.config)
      end

      def run(force: false)
        caps = @ctx.capabilities
        inventory = Slack::Inventory.new(@ctx.client, caps).fetch
        store.prune_channels(inventory.channels.map(&:id))
        inventory.channels.each { |c| store.save_channel(c) }
        mode = store.begin_scan(SCAN, max_age: config.max_age_seconds, force: force)
        @ctx.logger.info("Resuming interrupted scan.") if mode == :resumed
        setup(caps)
        scan_all(inventory.channels)
        store.finish_scan(SCAN)
        @ctx.cache.set_meta("scan.#{SCAN}.notes", JSON.generate(inventory.notes))
        @ctx.cache.set_meta("scan.#{SCAN}.source", inventory.source)
        Result.new(channels: inventory.channels, notes: inventory.notes, source: inventory.source,
                   unknown: unknown_count(inventory.channels), resumed: mode == :resumed)
      end

      private

      def store = @ctx.store
      def config = @ctx.config

      def setup(caps)
        @caps = caps
        @identity = Slack::Identity.new(user_id: caps.bot_user_id, bot_id: caps.bot_id)
        @history = Slack::History.new(@ctx.client, caps)
        @analytics = nil
        @analytics_map = nil
        return unless caps.available?(:analytics)

        @analytics = Slack::Analytics.new(@ctx.client, store, lookback_days: config["analytics.lookback_days"])
        @analytics_map = @analytics.activity_map(@ctx.now)
        @ctx.logger.warn("Analytics returned no day files; falling back to message history.") if @analytics_map.nil?
      rescue Slack::ApiError, Error => e
        @ctx.logger.warn("Analytics unavailable (#{e.message}); falling back to message history.")
        @analytics_map = nil
      end

      def scan_all(channels)
        progress = Progress.build(@ctx, total: channels.size, title: "Scanning")
        channels.each do |channel|
          unless store.done?(SCAN, channel.id)
            scan_channel(channel) unless @exclusions.excluded?(channel)
            store.mark_done(SCAN, channel.id)
          end
          progress.advance
        end
        progress.finish
      end

      def scan_channel(channel)
        activity, messages = resolve_activity(channel)
        store.save_activity(activity)
        discover_warnings(channel, activity, messages)
      rescue Error => e
        @ctx.logger.warn("Skipping #{channel.name}: #{e.message}")
        store.save_activity(Activity.unknown(channel.id))
      end

      def resolve_activity(channel)
        activity = nil
        row = channel.public? && @analytics_map && @analytics_map[channel.id]
        if row
          activity = analytics_activity(channel, row)
          # Bots posted but no human did within the short window: read history to see how long humans were silent.
          return [activity, nil] unless activity.human_unknown && @history.available?
        end

        result = @history.recent(channel.id, pages: 3)
        return [activity || Activity.unknown(channel.id), nil] unless result

        [history_activity(channel, result), result.messages]
      end

      def history_activity(channel, result)
        sum = Slack::Classifier.summarize(result.messages, @identity)
        Activity.new(channel_id: channel.id, last_message_ts: sum.last_message, last_human_ts: sum.last_human,
                     last_bot_ts: sum.last_bot, human_count: sum.human_count, bot_count: sum.bot_count,
                     unknown: false, human_unknown: sum.last_human.nil? && result.more, bot_names: sum.bot_names,
                     source: result.source)
      end

      def analytics_activity(channel, row)
        last = day_end(row.date_last_active)
        human = day_end(row.last_human_date)
        window_messages = row.human_count + row.bot_count
        human_unknown = false
        if human.nil?
          if window_messages.zero?
            human = last
          elsif @analytics.lookback < config["archive.human_inactive_days"]
            human_unknown = true
          end
        end
        Activity.new(channel_id: channel.id, last_message_ts: last, last_human_ts: human, last_bot_ts: day_end(row.last_bot_date),
                     human_count: row.human_count, bot_count: row.bot_count, unknown: false, human_unknown: human_unknown,
                     bot_names: [], source: "admin.analytics.getFile")
      end

      def day_end(date)
        date && Time.utc(*date.split("-").map(&:to_i), 23, 59, 59).to_f
      end

      def discover_warnings(channel, activity, messages)
        return unless @identity.user_id || @identity.bot_id
        return unless Rules.stale_kind(activity, config, @ctx.now) || store.latest_warnings[channel.id]

        messages ||= @history.recent(channel.id, pages: 1)&.messages
        return unless messages

        Slack::Messages.warnings(messages, channel.id, @identity, grace_days: config["archive.grace_days"]).each do |warning|
          warning.kept_at = kept_at_for(channel, warning, messages)
          store.save_warning(warning)
        end
      end

      def kept_at_for(channel, warning, messages)
        parent = messages.find { |m| m["ts"] == warning.message_ts }
        return nil unless parent && parent["reply_count"].to_i.positive?

        replies = @history.replies(channel.id, warning.message_ts)
        replies && Slack::Messages.kept_at(replies.messages, warning.message_ts, @identity)
      end

      def unknown_count(channels)
        activities = store.activities
        channels.count { |c| !@exclusions.excluded?(c) && (activities[c.id].nil? || activities[c.id].unknown?) }
      end
    end
  end
end
