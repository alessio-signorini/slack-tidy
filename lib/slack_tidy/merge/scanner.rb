# frozen_string_literal: true

require "json"

module SlackTidy
  module Merge
    # Channels that are neither excluded nor archive candidates, plus the archive plan they were derived from.
    def self.eligible_channels(context, exclusions)
      plan = Archive::Planner.new(context, exclusions: exclusions).build
      candidates = (plan.bucket(:ready) + plan.bucket(:grace) + plan.bucket(:will_warn)).map { |e| e.channel.id }
      channels = context.store.channels.select { |c| exclusions.included?(c) && !exclusions.excluded?(c) && !candidates.include?(c.id) }
      [channels, plan]
    end

    # `merge scan`: eligible channels, their members and a hash of a message sample.
    class Scanner
      SCAN = "merge"
      Result = Struct.new(:channels, :notes, :members_unknown, :no_sample, keyword_init: true)

      def initialize(context, exclusions:)
        @ctx = context
        @exclusions = exclusions
      end

      def run(force: false)
        channels, archive_plan = Merge.eligible_channels(@ctx, @exclusions)
        store.begin_scan(SCAN, max_age: @ctx.config.max_age_seconds, force: force)
        sampler = Sampler.new(@ctx)
        reader = MemberReader.new(@ctx)
        progress = Progress.build(@ctx, total: channels.size, title: "Scanning")
        channels.each do |channel|
          scan_channel(channel, sampler, reader) unless store.done?(SCAN, channel.id)
          progress.advance
        end
        progress.finish
        store.finish_scan(SCAN)
        build_result(channels, archive_plan)
      end

      private

      def store = @ctx.store

      def scan_channel(channel, sampler, reader)
        ids, source = reader.members(channel)
        store.save_members(channel.id, ids, source) if ids
        store.mark_members_known(channel.id) if ids
        sample = sampler.fetch(channel)
        save_sample(channel, sample) if sample
        store.mark_done(SCAN, channel.id)
      rescue Error => e
        @ctx.logger.warn("Skipping #{channel.name}: #{e.message}")
        store.mark_done(SCAN, channel.id)
      end

      def save_sample(channel, sample)
        keep = @ctx.config["cache.store_messages"] ? sample.messages : nil
        store.save_merge_sample(channel.id, sample_hash: sample.sample_hash, last_message_ts: sample.last_ts, weekly: sample.weekly,
                                            message_count: sample.messages.size, source: sample.source, messages: keep)
      end

      def build_result(channels, archive_plan)
        known = store.members
        samples = store.merge_samples
        Result.new(channels: channels, notes: archive_plan.notes, members_unknown: channels.count { |c| !known.key?(c.id) },
                   no_sample: channels.count { |c| !samples.key?(c.id) })
      end
    end

    # Members through the first usable strategy: conversations.members, then Discovery, else counts only.
    class MemberReader
      def initialize(context)
        @ctx = context
        @caps = context.capabilities
      end

      def members(channel)
        if @caps.available?(:bot) && (channel.public? || channel.is_member)
          begin
            return [@ctx.client.paginate("conversations.members", role: :bot, key: "members", params: { channel: channel.id }),
                    "conversations.members"]
          rescue Slack::ApiError => e
            raise unless e.unavailable?
          end
        end
        return nil unless @caps.available?(:discovery)

        [Slack::Discovery.new(@ctx.client).members(channel.id), "discovery"]
      rescue Slack::ApiError => e
        raise unless e.unavailable?

        nil
      end
    end
  end
end
