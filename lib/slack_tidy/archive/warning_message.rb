# frozen_string_literal: true

require "erb"
require "json"

module SlackTidy
  module Archive
    # Builds the warning post: ERB text, Block Kit blocks, and the metadata that carries our state.
    class WarningMessage
      DEFAULT_TEMPLATE = <<~ERB
        :wave: This channel has had no activity since *<%= last_activity_date %>*. It will be *archived on <%= archive_date %>*.
        *To keep it, reply in this thread or add any reaction to this message.* If archiving is fine, no need to do anything.
        Archived channels can be found in search and unarchived by any member.
      ERB

      def initialize(config)
        @config = config
      end

      def template
        path = @config["archive.warning_template"]
        return DEFAULT_TEMPLATE unless path

        raise ConfigError.new("Warning template not found: #{path}", hint: "Check archive.warning_template.") unless File.exist?(path)

        File.read(path)
      end

      def text(channel:, activity:, archive_after:)
        ERB.new(template, trim_mode: "-").result_with_hash(
          last_activity_date: Ts.date(activity&.last_message_ts) || "the beginning",
          archive_date: archive_after.strftime("%Y-%m-%d"), channel_name: channel.name,
          grace_days: @config["archive.grace_days"]
        ).strip
      end

      def params(channel:, activity:, warned_at:, archive_after:, rule:, run_id:)
        body = text(channel: channel, activity: activity, archive_after: archive_after)
        {
          channel: channel.id, text: "#{body}\n#{Slack::Classifier::MARKER}", unfurl_links: false,
          blocks: [{ type: "section", text: { type: "mrkdwn", text: body } },
                   { type: "context", elements: [{ type: "mrkdwn", text: Slack::Classifier::MARKER }] }],
          metadata: { event_type: Slack::Messages::EVENT_WARNING,
                      event_payload: { version: 1, warned_at: warned_at.iso8601, archive_after: archive_after.iso8601,
                                       rule: rule, run_id: run_id } }
        }
      end
    end
  end
end
