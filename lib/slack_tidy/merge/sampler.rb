# frozen_string_literal: true

require "digest"
require "uri"

module SlackTidy
  module Merge
    Sample = Struct.new(:messages, :last_ts, :sample_hash, :weekly, :source, keyword_init: true) do
      def empty? = messages.empty?
      def chars = messages.sum(&:length)
    end

    # Recent human messages for one channel, cleaned and capped. Kept in memory unless cache.store_messages is on.
    class Sampler
      MAX_THREAD_FETCHES = 5

      def initialize(context, history: nil)
        @ctx = context
        @config = context.config
        @history = history || Slack::History.new(context.client, context.capabilities)
        caps = context.capabilities
        @identity = Slack::Identity.new(user_id: caps.bot_user_id, bot_id: caps.bot_id)
      end

      # nil when no strategy can read the channel.
      def fetch(channel)
        window_start = @ctx.now.to_f - (@config["merge.sample_days"] * 86_400)
        result = @history.recent(channel.id, pages: 2, oldest: Ts.format(window_start), metadata: false)
        return nil unless result

        humans = result.messages.select { |m| Slack::Classifier.kind(m, @identity) == :human }
        humans += thread_replies(channel, result.messages)
        build(humans, result.source)
      end

      def build(humans, source)
        newest = humans.sort_by { |m| -m["ts"].to_f }
        texts = []
        budget = @config["merge.max_tokens_per_channel"] * 4
        used = 0
        newest.first(@config["merge.sample_messages"]).each do |msg|
          text = self.class.clean(msg["text"], @config["merge.max_chars_per_message"])
          next if text.empty? || used + text.length > budget

          texts << text
          used += text.length
        end
        Sample.new(messages: texts, last_ts: newest.first && newest.first["ts"], sample_hash: Digest::SHA256.hexdigest(texts.join("\n")),
                   weekly: weekly(newest), source: source)
      end

      def self.clean(text, max_chars)
        out = text.to_s.dup
        out.gsub!(/<@[UW][A-Z0-9]+(?:\|[^>]*)?>/, "@user")
        out.gsub!(/<#[CG][A-Z0-9]+\|([^>]*)>/, '#\1')
        out.gsub!(/<!(?:here|channel|everyone)[^>]*>/, "@here")
        out.gsub!(%r{<(https?://[^>|]+)(?:\|[^>]*)?>}) { domain(Regexp.last_match(1)) }
        out.gsub!(%r{https?://[^\s>]+}) { |url| domain(url) }
        out = out.gsub(/\s+/, " ").strip
        out.length > max_chars ? "#{out[0, max_chars - 1]}…" : out
      end

      def self.domain(url)
        URI.parse(url).host || "link"
      rescue URI::InvalidURIError
        "link"
      end

      private

      def thread_replies(channel, messages)
        parents = messages.select { |m| m["reply_count"].to_i.positive? && m["thread_ts"] }.first(MAX_THREAD_FETCHES)
        parents.flat_map do |parent|
          replies = @history.replies(channel.id, parent["thread_ts"])
          replies ? replies.messages.select { |m| Slack::Classifier.kind(m, @identity) == :human } : []
        end
      end

      # Counts of sampled messages per week, oldest week first.
      def weekly(messages)
        weeks = (@config["merge.sample_days"] / 7.0).ceil
        counts = Array.new(weeks, 0)
        messages.each do |msg|
          index = ((@ctx.now.to_f - msg["ts"].to_f) / (7 * 86_400)).floor
          counts[weeks - 1 - index] += 1 if index >= 0 && index < weeks
        end
        counts
      end
    end
  end
end
