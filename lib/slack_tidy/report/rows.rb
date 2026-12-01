# frozen_string_literal: true

module SlackTidy
  module Report
    # Plain-hash rows shared by the table, JSON and HTML renderers.
    module Rows
      module_function

      def channel_row(channel, activity = nil, **extra)
        {
          channel_id: channel.id, name: channel.name, private: channel.private?, members: channel.member_count,
          created: Ts.date(channel.created), last_activity: Ts.date(activity&.last_message_ts),
          last_human: Ts.date(activity&.last_human_ts), last_bot: Ts.date(activity&.last_bot_ts),
          human_count: activity&.human_count, bot_count: activity&.bot_count, source: activity&.source || channel.source,
          bot_names: activity&.bot_names || []
        }.merge(extra)
      end
    end
  end
end
