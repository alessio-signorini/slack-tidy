# frozen_string_literal: true

require "json"
require "fileutils"

module SlackTidy
  module Cleanup
    # Writes everything readable about a channel before it is deleted.
    class Exporter
      def initialize(context, dir)
        @ctx = context
        @dir = dir
      end

      def export(channel)
        data = {
          exported_at: @ctx.now.iso8601, channel: info(channel), members: members(channel), messages: messages(channel)
        }
        FileUtils.mkdir_p(@dir)
        path = File.join(@dir, "#{channel.id}-#{channel.name.to_s.gsub(/[^\w-]/, '_')}-#{@ctx.now.strftime('%Y%m%dT%H%M%SZ')}.json")
        File.write(path, JSON.pretty_generate(data), perm: 0o600)
        path
      end

      private

      def info(channel)
        base = channel.to_h
        return base unless @ctx.capabilities.available?(:bot)

        base.merge("slack_info" => @ctx.client.call("conversations.info", role: :bot, params: { channel: channel.id })["channel"])
      rescue Slack::ApiError => e
        raise unless e.unavailable?

        base
      end

      def members(channel)
        if @ctx.capabilities.available?(:bot)
          list = read do
            @ctx.client.paginate("conversations.members", role: :bot, key: "members", params: { channel: channel.id })
          end
        end
        return { source: "conversations.members", ids: list } if list

        if @ctx.capabilities.available?(:discovery)
          list = read { Slack::Discovery.new(@ctx.client).members(channel.id) }
          return { source: "discovery", ids: list } if list
        end
        { source: nil, ids: nil, note: "members not readable with the available tokens" }
      end

      def messages(channel)
        result = Slack::History.new(@ctx.client, @ctx.capabilities).recent(channel.id, pages: 1000, metadata: false)
        return { source: nil, items: nil, note: "history not readable with the available tokens" } unless result

        { source: result.source, items: result.messages }
      end

      def read
        yield
      rescue Slack::ApiError => e
        raise unless e.unavailable?

        nil
      end
    end
  end
end
