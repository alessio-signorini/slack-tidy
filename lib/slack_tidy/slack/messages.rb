# frozen_string_literal: true

require "time"

module SlackTidy
  module Slack
    # Recognizes the warnings and keep acknowledgements that slack-tidy posts. State lives in Slack.
    module Messages
      EVENT_WARNING = "slack_tidy_archive_warning"
      EVENT_KEPT = "slack_tidy_archive_kept"

      module_function

      def own_bot_message?(msg, identity)
        (identity&.bot_id && msg["bot_id"] == identity.bot_id) || (identity&.user_id && msg["user"] == identity.user_id) || false
      end

      # Metadata first; the hidden marker in the text is the fallback when metadata cannot be read.
      def warning_from(msg, channel_id, identity, grace_days:)
        return nil unless own_bot_message?(msg, identity)

        meta = msg["metadata"]
        if meta && meta["event_type"] == EVENT_WARNING
          payload = meta["event_payload"] || {}
          Warning.new(channel_id: channel_id, message_ts: msg["ts"], warned_at: Time.parse(payload["warned_at"]),
                      archive_after: Time.parse(payload["archive_after"]), rule: payload["rule"], run_id: payload["run_id"],
                      source: "slack metadata")
        elsif msg["text"].to_s.include?(Classifier::MARKER)
          warned_at = Time.at(msg["ts"].to_f).utc
          Warning.new(channel_id: channel_id, message_ts: msg["ts"], warned_at: warned_at,
                      archive_after: warned_at + (grace_days * 86_400), rule: "inactive", source: "slack marker")
        end
      rescue ArgumentError, TypeError
        nil
      end

      def warnings(messages, channel_id, identity, grace_days:)
        messages.filter_map { |m| warning_from(m, channel_id, identity, grace_days: grace_days) }
      end

      # Returns the Time a keep acknowledgement was recorded for this warning, from thread replies.
      def kept_at(replies, warning_ts, identity)
        ack = replies.find do |m|
          own_bot_message?(m, identity) && m.dig("metadata", "event_type") == EVENT_KEPT &&
            m.dig("metadata", "event_payload", "warning_ts") == warning_ts
        end
        ack && Time.parse(ack.dig("metadata", "event_payload", "kept_at"))
      rescue ArgumentError, TypeError
        nil
      end
    end
  end
end
