# frozen_string_literal: true

module SlackTidy
  module Slack
    Identity = Struct.new(:user_id, :bot_id, keyword_init: true)

    # §6.2: what counts as human or bot activity.
    module Classifier
      IGNORED_SUBTYPES = %w[channel_join channel_leave channel_topic channel_purpose channel_name channel_archive
                            channel_unarchive pinned_item unpinned_item].freeze
      HUMAN_SUBTYPES = [nil, "thread_broadcast", "file_share", "me_message"].freeze
      MARKER = "‹slack-tidy:warning:v1›"

      Summary = Struct.new(:last_message, :last_human, :last_bot, :human_count, :bot_count, :bot_names, keyword_init: true)

      module_function

      def own?(msg, identity)
        return true if msg.dig("metadata", "event_type").to_s.start_with?("slack_tidy_")
        return true if msg["text"].to_s.include?(MARKER)
        return false unless identity

        (identity.bot_id && msg["bot_id"] == identity.bot_id) || (identity.user_id && msg["user"] == identity.user_id) || false
      end

      # :human, :bot or :ignored
      def kind(msg, identity = nil)
        return :ignored if own?(msg, identity)

        subtype = msg["subtype"]
        return :ignored if IGNORED_SUBTYPES.include?(subtype)
        return :bot if msg["bot_id"] || subtype == "bot_message"
        return :human if msg["user"] && HUMAN_SUBTYPES.include?(subtype)

        :ignored
      end

      # Thread replies count: a parent's latest_reply is activity of the parent's kind.
      def summarize(messages, identity = nil)
        summary = Summary.new(human_count: 0, bot_count: 0, bot_names: [])
        messages.each do |msg|
          kind = kind(msg, identity)
          next if kind == :ignored

          ts = [msg["ts"].to_f, msg["latest_reply"].to_f].max
          summary.last_message = [summary.last_message, ts].compact.max
          if kind == :human
            summary.human_count += 1
            summary.last_human = [summary.last_human, ts].compact.max
          else
            summary.bot_count += 1
            summary.last_bot = [summary.last_bot, ts].compact.max
            name = msg["username"] || msg.dig("bot_profile", "name")
            summary.bot_names << name if name && !summary.bot_names.include?(name)
          end
        end
        summary
      end
    end
  end
end
