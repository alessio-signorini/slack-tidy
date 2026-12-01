# frozen_string_literal: true

require "json"

module SlackTidy
  module Archive
    Entry = Struct.new(:channel, :activity, :bucket, :reason, :warning, :rule, :days_left, :keep, keyword_init: true)

    Plan = Struct.new(:rows, :active_count, :notes, :degraded, :unknown_count, keyword_init: true) do
      def bucket(id) = rows.select { |e| e.bucket == id }
      def degraded? = degraded ? true : false
    end

    # Turns cached scan data into the §6.6 buckets. Past-grace channels get a live keep-signal check.
    class Planner
      BUCKETS = [
        [:ready, "Ready to archive"],
        [:grace, "In grace period"],
        [:will_warn, "Will be warned"],
        [:bot_only, "Bot-only (suggested)"],
        [:kept, "Kept (cooldown)"],
        [:cannot_act, "Cannot act"],
        [:excluded, "Excluded"]
      ].freeze

      def initialize(context, exclusions:, keep_signal: nil, include_bot_only: false)
        @ctx = context
        @exclusions = exclusions
        @keep_signal = keep_signal
        @include_bot_only = include_bot_only
      end

      def build
        caps = @ctx.capabilities
        @caps = caps
        @activities = store.activities
        @warnings = store.latest_warnings
        channels = store.channels.select { |c| @exclusions.included?(c) }
        entries = channels.filter_map { |c| classify(c) }
        notes = JSON.parse(@ctx.cache.meta("scan.#{Scanner::SCAN}.notes") || "[]")
        Plan.new(rows: sort(entries), active_count: channels.size - entries.size, notes: notes,
                 degraded: caps.degraded?(Capabilities::ARCHIVE_CAPS) || notes.any?,
                 unknown_count: entries.count { |e| e.bucket == :cannot_act && (e.activity.nil? || e.activity.unknown?) })
      end

      private

      def store = @ctx.store
      def config = @ctx.config
      def now = @ctx.now

      def entry(channel, bucket, reason: nil, **extra)
        Entry.new(channel: channel, activity: @activities[channel.id], bucket: bucket, reason: reason, **extra)
      end

      def classify(channel)
        reason = @exclusions.reason(channel)
        return entry(channel, :excluded, reason: reason) if reason

        warning = @warnings[channel.id]
        if warning&.kept?
          cooldown_end = warning.kept_at + (config["archive.keep_cooldown_days"] * 86_400)
          return entry(channel, :kept, reason: "kept; no new warning before #{cooldown_end.strftime('%Y-%m-%d')}", warning: warning) if now < cooldown_end
        elsif warning
          return classify_warned(channel, warning)
        end
        classify_unwarned(channel)
      end

      def classify_warned(channel, warning)
        activity = @activities[channel.id]
        if activity&.last_human_ts && activity.last_human_ts > warning.warned_at.to_f
          return entry(channel, :kept, reason: "human activity since the warning", warning: warning)
        end

        if now < warning.archive_after
          days = ((warning.archive_after - now) / 86_400.0).ceil
          return entry(channel, :grace, reason: "archives in #{days} day(s)", warning: warning, days_left: days)
        end
        ready_or_blocked(channel, warning)
      end

      def ready_or_blocked(channel, warning)
        blocked = Rules.cannot_archive_reason(channel,
                                              @caps) || (Rules.keep_verifiable?(@caps) ? nil : "cannot verify keep signal (needs reactions:read or Discovery)")
        return entry(channel, :cannot_act, reason: blocked, warning: warning) if blocked
        return entry(channel, :ready, reason: "grace period over", warning: warning) unless @keep_signal

        keep = @keep_signal.check(channel, warning)
        case keep.status
        when :keep then entry(channel, :kept, reason: "keep signal: #{keep.reasons.first(3).join(', ')}", warning: warning, keep: keep)
        when :none then entry(channel, :ready, reason: "grace period over, no keep signal", warning: warning, keep: keep)
        else entry(channel, :cannot_act, reason: keep.reasons.first, warning: warning, keep: keep)
        end
      end

      def classify_unwarned(channel)
        activity = @activities[channel.id]
        stale = Rules.stale_kind(activity, config, now)
        return nil if stale.nil?
        return entry(channel, :cannot_act, reason: "activity unknown (no readable source); never auto-warned") if stale == :unknown
        return entry(channel, :excluded, reason: "channel younger than #{config['archive.min_channel_age_days']} days") if Rules.too_young?(channel, config, now)

        if stale == :bot_only && !(config["archive.warn_bot_only"] || @include_bot_only)
          return entry(channel, :bot_only, reason: "no human messages for #{config['archive.human_inactive_days']}+ days")
        end

        blocked = Rules.cannot_warn_reason(channel, @caps, config)
        return entry(channel, :cannot_act, reason: "cannot warn: #{blocked}") if blocked

        entry(channel, :will_warn, reason: stale == :bot_only ? "bot-only channel" : "no activity", rule: stale.to_s)
      end

      def sort(entries)
        order = BUCKETS.map(&:first)
        entries.sort_by { |e| [order.index(e.bucket), e.activity&.last_message_ts || 0, e.channel.name] }
      end
    end
  end
end
