# frozen_string_literal: true

module SlackTidy
  module Slack
    # Reads messages through the first usable strategy: Discovery, then conversations.history with the bot token.
    class History
      Result = Struct.new(:messages, :source, :more, keyword_init: true)

      def initialize(client, caps)
        @client = client
        @caps = caps
        @discovery = Discovery.new(client)
      end

      def available?
        @caps.available?(:discovery) || @caps.available?(:bot)
      end

      # Newest messages first. Returns nil when no strategy can read the channel.
      def recent(channel_id, pages: 3, oldest: nil, metadata: true)
        strategies(channel_id, pages: pages, oldest: oldest, metadata: metadata).each do |source, reader|
          result = attempt(source, reader)
          return result if result
        end
        nil
      end

      def replies(channel_id, thread_ts)
        if @caps.available?(:bot)
          begin
            body = @client.paginate("conversations.replies", role: :bot, key: "messages",
                                                             params: { channel: channel_id, ts: thread_ts, include_all_metadata: true })
            return Result.new(messages: body.reject { |m| m["ts"] == thread_ts }, source: "conversations.replies", more: false)
          rescue ApiError => e
            raise unless e.unavailable?
          end
        end
        return nil unless @caps.available?(:discovery)

        Result.new(messages: @discovery.replies(channel_id, thread_ts), source: "discovery", more: false)
      rescue ApiError => e
        raise unless e.unavailable?

        nil
      end

      private

      def strategies(channel_id, pages:, oldest:, metadata:)
        list = []
        if @caps.available?(:discovery)
          list << ["discovery", lambda {
            msgs, more = @discovery.history_with_more(channel_id, oldest: oldest, max_pages: pages)
            [msgs, more]
          }]
        end
        if @caps.available?(:bot)
          list << ["conversations.history", lambda {
            params = { channel: channel_id, oldest: oldest, include_all_metadata: metadata || nil }.compact
            @client.paginate_with_more("conversations.history", role: :bot, key: "messages", params: params, max_pages: pages)
          }]
        end
        list
      end

      def attempt(source, reader)
        messages, more = reader.call
        Result.new(messages: messages, source: source, more: more)
      rescue ApiError => e
        raise unless e.unavailable?

        nil
      end
    end
  end
end
