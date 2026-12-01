# frozen_string_literal: true

module SlackTidy
  module Slack
    # Adapter for the Discovery API (Enterprise only, enabled by Slack on request).
    # TODO(verify): every method name and parameter below must be checked against the documentation
    # Slack provides to your org when Discovery is enabled. They are all defined in METHODS.
    class Discovery
      METHODS = {
        list_conversations: "discovery.conversations.list",
        history: "discovery.conversations.history",
        replies: "discovery.conversations.history", # TODO(verify): thread replies may need a dedicated method
        members: "discovery.conversations.info" # TODO(verify): members may come from a different method
      }.freeze

      def initialize(client)
        @client = client
      end

      def list_conversations(limit: 200, &)
        @client.paginate(METHODS.fetch(:list_conversations), role: :discovery, key: "channels", limit: limit, &)
      end

      # Deleted message versions are dropped. TODO(verify): the field that marks deletions.
      def history(channel, oldest: nil, latest: nil, limit: 200, max_pages: nil)
        history_with_more(channel, oldest: oldest, latest: latest, limit: limit, max_pages: max_pages).first
      end

      # Returns [messages, more] where more is true if older pages were not read.
      def history_with_more(channel, oldest: nil, latest: nil, limit: 200, max_pages: nil)
        params = { channel: channel, oldest: oldest, latest: latest }.compact
        messages, more = @client.paginate_with_more(METHODS.fetch(:history), role: :discovery, key: "messages",
                                                                             params: params, limit: limit, max_pages: max_pages)
        [messages.reject { |m| m["subtype"] == "tombstone" || m["deleted"] || m["is_deleted"] }, more]
      end

      def replies(channel, thread_ts)
        history(channel).select { |m| m["thread_ts"] == thread_ts && m["ts"] != thread_ts }
      end

      def members(channel)
        body = @client.call(METHODS.fetch(:members), role: :discovery, params: { channel: channel })
        Array(body["members"] || body.dig("channel", "members"))
      end
    end
  end
end
